=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'base64'
require 'fileutils'
require 'json'
require 'securerandom'
require 'set'
require 'tmpdir'
require 'uri'

module Arachni
module Support

# Process-local secret references and output redaction.
module Secrets

    REFERENCE_KEY       = '$secret_ref'.freeze
    REDACTED            = '[REDACTED]'.freeze
    REDACTED_REFERENCE  = { REFERENCE_KEY => 'redacted' }.freeze
    TOKEN_PATTERN       = /\A[0-9a-f]{64}\z/.freeze
    MAX_SECRET_BYTES    = 1024 * 1024
    MAX_REFERENCE_BYTES = MAX_SECRET_BYTES * 2

    SECRET_KEYS = %r{\A(?:
        authentication_(?:username|password)|
        proxy_(?:username|password)|
        username|
        cookie_string|
        ssl_key_(?:filepath|password)|
        server_ssl_private_key|
        client_ssl_private_key|
        password|passwd|
        api[-_]?key|
        access[-_]?token|
        refresh[-_]?token|
        auth[-_]?token|
        client[-_]?secret|
        private[-_]?key|
        secret|
        token
    )\z}ix.freeze

    SENSITIVE_HEADERS = %r{\A(?:
        authorization|
        proxy-authorization|
        cookie|
        set-cookie|
        x-api-key|
        api-key|
        x-auth-token
    )\z}ix.freeze

    STRUCTURED_NAMES = '(?:password|passwd|api[-_]?key|access[-_]?token|' \
        'refresh[-_]?token|auth[-_]?token|client[-_]?secret|secret|token)'

    class Error < Arachni::Error
    end

    def reference( value, expires_at: nil )
        return value if value.nil? || reference?( value )

        value = value.to_s
        return value if value.empty?
        fail Error, 'Secret exceeds size limit.' if value.bytesize > MAX_SECRET_BYTES

        ensure_root!
        token = SecureRandom.hex( 32 )
        path  = reference_path token
        data  = ::JSON.generate(
            'format'     => 'arachni-secret-reference',
            'version'    => 1,
            'token'      => token,
            'expires_at' => expires_at && expires_at.to_f,
            'encoding'   => value.encoding.name,
            'value'      => ::Base64.strict_encode64( value.b )
        )

        File.open(
            path,
            File::WRONLY | File::CREAT | File::EXCL,
            0600
        ) do |file|
            file.write data
            file.flush
            file.fsync
        end

        owned[token] = Process.pid
        remember value if !Thread.current[:arachni_secret_skip_remember]
        register_cleanup
        { REFERENCE_KEY => token }
    rescue Error
        raise
    rescue => e
        raise Error, "Could not create secret reference: #{e.class}."
    end

    def reference?( value )
        value.is_a?( Hash ) &&
            value.keys.map(&:to_s) == [REFERENCE_KEY] &&
            value.keys.size == 1
    end

    def resolve( value, remember: true )
        if !reference?( value )
            self.remember value if remember
            return value
        end

        token = value.values.first.to_s
        fail Error, 'Secret reference is unavailable.' if token == 'redacted'
        fail Error, 'Malformed secret reference.' if token !~ TOKEN_PATTERN

        ensure_root!
        path = reference_path token
        stat = File.lstat path
        if !stat.file? || stat.uid != Process.euid || (stat.mode & 0077) != 0 ||
            stat.size > MAX_REFERENCE_BYTES
            fail Error, 'Secret reference is unavailable.'
        end

        cached = cache[token]
        if cached
            if cached[:expires_at] && Time.now.to_f >= cached[:expires_at]
                forget value
                fail Error, 'Secret reference has expired.'
            end
            return cached[:value].dup
        end

        document = ::JSON.parse(
            IO.binread( path ),
            create_additions: false,
            max_nesting:      8
        )
        expected_keys = %w(encoding expires_at format token value version)
        fail Error, 'Malformed secret reference.' \
            if !document.is_a?( Hash ) || document.keys.sort != expected_keys
        fail Error, 'Malformed secret reference.' \
            if document['format'] != 'arachni-secret-reference' ||
                document['version'] != 1 || document['token'] != token

        expires_at = document['expires_at']
        fail Error, 'Malformed secret reference.' \
            if !expires_at.nil? && !expires_at.is_a?( Numeric )

        if expires_at && Time.now.to_f >= expires_at
            forget value
            fail Error, 'Secret reference has expired.'
        end

        encoding = Encoding.find document['encoding'].to_s
        secret = ::Base64.strict_decode64( document['value'].to_s ).
            force_encoding( encoding )
        fail Error, 'Secret exceeds size limit.' if secret.bytesize > MAX_SECRET_BYTES

        cache[token] = { value: secret, expires_at: expires_at }
        remember secret if remember
        secret.dup
    rescue Error
        raise
    rescue Errno::ENOENT
        raise Error, 'Secret reference is unavailable.'
    rescue ::JSON::ParserError, ::JSON::NestingError, ArgumentError
        raise Error, 'Malformed secret reference.'
    rescue => e
        raise Error, "Could not resolve secret reference: #{e.class}."
    end

    def preload( object )
        each_reference( object ) { |reference| resolve reference }
        object
    end

    def without_remembering
        previous = Thread.current[:arachni_secret_skip_remember]
        Thread.current[:arachni_secret_skip_remember] = true
        yield
    ensure
        Thread.current[:arachni_secret_skip_remember] = previous
    end

    def materialize( object )
        return resolve( object ) if reference?( object )

        case object
        when Hash
            object.each_with_object({}) do |(key, value), resolved|
                resolved[key] = materialize value
            end
        when Array
            object.map { |value| materialize value }
        when Set
            Set.new object.map { |value| materialize value }
        else
            object
        end
    end

    # Replaces secret-bearing option values with references while retaining the
    # original collection shape.
    def protect( object )
        return object.dup if reference?( object )

        case object
        when Hash
            object.each_with_object({}) do |(key, value), protected|
                protected[key] = case key.to_s
                                     when 'cookies'
                                         protect_values value
                                     when 'request_headers', 'headers'
                                         protect_headers value
                                     else
                                         secret_key?( key ) ?
                                             protect_values( value ) : protect( value )
                                 end
            end
        when Array
            object.map { |value| protect value }
        when Set
            Set.new object.map { |value| protect value }
        else
            object
        end
    end

    def protect_headers( headers )
        return headers if !headers.is_a?( Hash )

        headers.each_with_object({}) do |(name, value), protected|
            protected[name] = sensitive_header?( name ) ?
                protect_values( value ) : protect( value )
        end
    end

    def resolve_headers( headers )
        return headers if !headers.is_a?( Hash )

        headers.each_with_object({}) do |(name, value), resolved|
            resolved[name] = sensitive_header?( name ) ?
                resolve_secret_values( value ) : materialize( value )
        end
    end

    def resolve_values( values )
        return values if !values.is_a?( Hash )

        values.each_with_object({}) do |(name, value), resolved|
            resolved[name] = resolve_secret_values value
        end
    end

    def remember( value )
        return value if !value.is_a?( String ) || value.empty?

        values = known_values
        values << value.dup if !values.include?( value )
        value
    end

    def redact( object )
        return REDACTED_REFERENCE.dup if reference?( object )

        case object
        when Hash
            object.each_with_object({}) do |(key, value), redacted|
                safe_key = key.is_a?( String ) ? redact_string( key ) : key
                if redacted.include?( safe_key )
                    suffix = 2
                    suffix += 1 while redacted.include?( "#{safe_key} [#{suffix}]" )
                    safe_key = "#{safe_key} [#{suffix}]"
                end

                redacted[safe_key] = case key.to_s
                                         when 'cookies'
                                             redact_cookies value
                                         when 'request_headers', 'headers'
                                             redact_headers value
                                         else
                                             secret_key?( key ) ?
                                                 redact_values( value ) : redact( value )
                                     end
            end
        when Array
            object.map { |value| redact value }
        when Set
            Set.new object.map { |value| redact value }
        when String
            redact_string object
        else
            object
        end
    end

    def clear
        pid = Process.pid
        owned.dup.each do |token, creator|
            next if creator != pid
            FileUtils.rm_f reference_path( token )
            owned.delete token
        end

        cache.clear
        known_by_pid.delete pid
        Dir.rmdir root if Dir.exist?( root ) && Dir.empty?( root )
        true
    rescue SystemCallError
        true
    end

    def forget( reference )
        return false if !reference?( reference )
        token = reference.values.first.to_s
        cache.delete token
        if owned[token] == Process.pid
            FileUtils.rm_f reference_path( token )
            owned.delete token
        end
        true
    end

    def root
        File.join Dir.tmpdir, "arachni-secrets-#{Process.euid}"
    end

    private

    def resolve_secret_values( value )
        return resolve( value ) if reference?( value ) || value.is_a?( String )

        case value
        when Hash
            value.each_with_object({}) do |(key, item), resolved|
                resolved[key] = resolve_secret_values item
            end
        when Array
            value.map { |item| resolve_secret_values item }
        when Set
            Set.new value.map { |item| resolve_secret_values item }
        else
            value
        end
    end

    def protect_values( value )
        return value.dup if reference?( value )

        case value
        when Hash
            value.each_with_object({}) do |(key, item), protected|
                protected[key] = protect_values item
            end
        when Array
            value.map { |item| protect_values item }
        when Set
            Set.new value.map { |item| protect_values item }
        when String
            reference value
        else
            value
        end
    end

    def redact_values( value )
        case value
        when Hash
            value.each_with_object({}) do |(key, item), redacted|
                redacted[key] = redact_values item
            end
        when Array
            value.map { |item| redact_values item }
        when Set
            Set.new value.map { |item| redact_values item }
        when String
            REDACTED
        else
            value
        end
    end

    def redact_cookies( value )
        if value.is_a?( Hash ) && (value.key?( :inputs ) || value.key?( 'inputs' ))
            return value.each_with_object({}) do |(key, item), redacted|
                redacted[key] = %w(inputs default_inputs).include?( key.to_s ) ?
                    redact_values( item ) : redact( item )
            end
        end

        case value
        when Array
            value.map { |item| redact_cookies item }
        when Set
            Set.new value.map { |item| redact_cookies item }
        else
            redact_values value
        end
    end

    def redact_headers( headers )
        return redact( headers ) if !headers.is_a?( Hash )

        headers.each_with_object({}) do |(name, value), redacted|
            redacted[name] = sensitive_header?( name ) ?
                redact_values( value ) : redact( value )
        end
    end

    def redact_string( string )
        if string.valid_encoding? && %w({ [).include?( string.lstrip[0] )
            begin
                parsed = ::JSON.parse(
                    string, create_additions: false, max_nesting: 64
                )
                return ::JSON.generate( redact( parsed ) )
            rescue ::JSON::ParserError, ::JSON::NestingError
            end
        end

        redacted = string.dup

        known_variants.each do |secret|
            redacted.gsub! secret, REDACTED
        end

        return redacted if !redacted.valid_encoding?

        redacted.gsub!(
            /((?<!:)\b(?:authorization|proxy-authorization|cookie|set-cookie|
                x-api-key|api-key|x-auth-token)\s*:\s*)([^\r\n]*)/ix,
            "\\1#{REDACTED}"
        )
        redacted.gsub!(
            /((?:\A|[?&;])#{STRUCTURED_NAMES}=)([^&;\s]*)/i,
            "\\1#{REDACTED}"
        )
        redacted.gsub!(
            /((?:^|[,\s{])["']?#{STRUCTURED_NAMES}["']?\s*(?::|=>)\s*)
                (?:"(?:\\.|[^"])*"|'(?:\\.|[^'])*'|[^,}\s]+)/ix,
            "\\1#{REDACTED}"
        )
        redacted.gsub!(
            %r{(\bhttps?://)([^/@\s:]+):([^/@\s]+)@}i,
            "\\1#{REDACTED}:#{REDACTED}@"
        )
        redacted
    rescue Encoding::CompatibilityError, ArgumentError
        string.dup
    end

    def known_variants
        known_values.flat_map do |value|
            next [] if value.bytesize < 4

            [
                value,
                ::URI.encode_www_form_component( value ),
                ::Base64.strict_encode64( value.b ),
                value.downcase,
                value.upcase
            ]
        rescue ArgumentError
            [value]
        end.compact.uniq.sort_by { |value| -value.bytesize }
    end

    def secret_key?( key )
        key.to_s =~ SECRET_KEYS
    end

    def sensitive_header?( name )
        name.to_s =~ SENSITIVE_HEADERS
    end

    def each_reference( object, &block )
        if reference?( object )
            block.call object
            return
        end

        case object
        when Hash
            object.each_value { |value| each_reference value, &block }
        when Array, Set
            object.each { |value| each_reference value, &block }
        end
    end

    def ensure_root!
        begin
            Dir.mkdir root, 0700
        rescue Errno::EEXIST
        end

        stat = File.lstat root
        if !stat.directory? || stat.uid != Process.euid || (stat.mode & 0077) != 0
            fail Error, 'Secret reference directory is unavailable.'
        end
    end

    def reference_path( token )
        File.join root, "#{token}.json"
    end

    def cache
        @cache_by_pid ||= {}
        @cache_by_pid[Process.pid] ||= {}
    end

    def owned
        @owned ||= {}
    end

    def known_by_pid
        @known_by_pid ||= {}
    end

    def known_values
        known_by_pid[Process.pid] ||= []
    end

    def register_cleanup
        return if @cleanup_registered
        @cleanup_registered = true
        at_exit { clear }
    end

    extend self
end

end
end
