=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'base64'
require 'fileutils'
require 'json'
require 'set'
require 'time'

module Arachni
module Support

# Bounded, versioned JSON persistence for native data.
module SafeData

    FORMAT    = 'arachni-safe-data'.freeze
    VERSION   = 1
    MAX_BYTES = 16 * 1024 * 1024
    MAX_ITEMS = 100_000
    MAX_DEPTH = 64
    MAX_REGEXP_BYTES = 1_024

    class Error < Arachni::Error
    end

    def dump( object )
        counter = [0]
        encoded = encode( object, 0, counter, {} )
        ::JSON.generate(
            'format'  => FORMAT,
            'version' => VERSION,
            'data'    => encoded
        )
    rescue Error
        raise
    rescue => e
        raise Error, "Could not encode safe data: #{e.class}"
    end

    def load( data )
        data = data.to_s
        fail Error, 'Safe data exceeds size limit.' if data.bytesize > MAX_BYTES

        document = ::JSON.parse(
            data,
            create_additions: false,
            max_nesting:      MAX_DEPTH * 4
        )
        exact_keys! document, %w(format version data)
        fail Error, 'Unknown safe data format.' if document['format'] != FORMAT
        fail Error, 'Unsupported safe data version.' if document['version'] != VERSION

        decode document['data'], 0, [0]
    rescue Error
        raise
    rescue ::JSON::ParserError, ::JSON::NestingError
        raise Error, 'Malformed safe data.'
    rescue => e
        raise Error, "Could not decode safe data: #{e.class}"
    end

    def write( path, object )
        object = Secrets.redact( object ) if redaction?
        directory = File.dirname( path )
        FileUtils.mkdir_p directory
        temporary = "#{path}.tmp-#{Process.pid}-#{Utilities.generate_token}"

        File.open(
            temporary,
            File::WRONLY | File::CREAT | File::EXCL,
            0600
        ) do |file|
            file.write dump( object )
            file.flush
            file.fsync
        end
        File.rename temporary, path
        path
    ensure
        FileUtils.rm_f temporary if temporary
    end

    def read( path )
        stat = File.lstat path
        fail Error, 'Safe data must be a regular file.' if !stat.file?
        fail Error, 'Safe data exceeds size limit.' if stat.size > MAX_BYTES

        load IO.binread( path )
    rescue Error
        raise
    rescue => e
        raise Error, "Could not read safe data: #{e.class}"
    end

    def with_redaction
        previous = Thread.current[:arachni_safe_data_redaction]
        Thread.current[:arachni_safe_data_redaction] = true
        yield
    ensure
        Thread.current[:arachni_safe_data_redaction] = previous
    end

    private

    def redaction?
        Thread.current[:arachni_safe_data_redaction]
    end

    def encode( object, depth, counter, seen )
        count! counter, depth

        case object
        when NilClass, TrueClass, FalseClass, Integer
            object
        when Float
            tagged 'float', object.finite? ? object.to_s :
                (object.nan? ? 'nan' : object.positive? ? 'infinity' : '-infinity')
        when String
            {
                '$type'    => 'string',
                'encoding' => object.encoding.name,
                'data'     => ::Base64.strict_encode64( object.b )
            }
        when Symbol
            tagged 'symbol', object.to_s
        when Time
            tagged 'time', object.iso8601( 9 )
        when Regexp
            {
                '$type'   => 'regexp',
                'source'  => object.source,
                'options' => object.options
            }
        when Array
            with_seen( object, seen ) do
                tagged 'array', object.map { |value| encode( value, depth + 1, counter, seen ) }
            end
        when Hash
            with_seen( object, seen ) do
                tagged(
                    'hash',
                    object.map do |key, value|
                        [
                            encode( key, depth + 1, counter, seen ),
                            encode( value, depth + 1, counter, seen )
                        ]
                    end
                )
            end
        when Set
            with_seen( object, seen ) do
                tagged 'set', object.map { |value| encode( value, depth + 1, counter, seen ) }
            end
        else
            fail Error, "Unsupported safe data type: #{object.class}."
        end
    end

    def decode( object, depth, counter )
        count! counter, depth
        return object if [NilClass, TrueClass, FalseClass, Integer].include?( object.class )

        fail Error, 'Malformed safe data value.' if !object.is_a?( Hash )
        type = object['$type']

        case type
        when 'float'
            exact_keys! object, %w($type data)
            decode_float object['data']
        when 'string'
            exact_keys! object, %w($type encoding data)
            decode_string object
        when 'symbol'
            exact_keys! object, %w($type data)
            bounded_string( object['data'] ).to_sym
        when 'time'
            exact_keys! object, %w($type data)
            Time.iso8601 bounded_string( object['data'] )
        when 'regexp'
            exact_keys! object, %w($type source options)
            fail Error, 'Malformed regular expression.' if !object['options'].is_a?( Integer )
            SafeRegexp.compile(
                bounded_string( object['source'], MAX_REGEXP_BYTES ),
                object['options']
            )
        when 'array'
            exact_keys! object, %w($type data)
            decode_array( object['data'], depth, counter )
        when 'hash'
            exact_keys! object, %w($type data)
            decode_hash( object['data'], depth, counter )
        when 'set'
            exact_keys! object, %w($type data)
            Set.new decode_array( object['data'], depth, counter )
        else
            fail Error, 'Unknown safe data type.'
        end
    rescue RegexpError, ArgumentError
        raise Error, "Malformed safe data #{type || 'value'}."
    end

    def decode_array( values, depth, counter )
        fail Error, 'Malformed safe data collection.' if !values.is_a?( Array )
        values.map { |value| decode( value, depth + 1, counter ) }
    end

    def decode_hash( entries, depth, counter )
        fail Error, 'Malformed safe data hash.' if !entries.is_a?( Array )

        entries.each_with_object({}) do |entry, hash|
            if !entry.is_a?( Array ) || entry.size != 2
                fail Error, 'Malformed safe data hash entry.'
            end

            key = decode( entry[0], depth + 1, counter )
            fail Error, 'Duplicate safe data hash key.' if hash.include?( key )
            hash[key] = decode( entry[1], depth + 1, counter )
        end
    end

    def decode_float( value )
        value = bounded_string value
        return Float::NAN      if value == 'nan'
        return Float::INFINITY if value == 'infinity'
        return -Float::INFINITY if value == '-infinity'

        fail Error, 'Malformed safe data float.' if value !~ /\A-?(?:0|[1-9]\d*)(?:\.\d+)?(?:e[+-]?\d+)?\z/i
        Float value
    end

    def decode_string( object )
        encoding = Encoding.find bounded_string( object['encoding'] )
        ::Base64.strict_decode64( bounded_string( object['data'], MAX_BYTES * 2 ) ).
            force_encoding( encoding )
    rescue Encoding::ConverterNotFoundError, Encoding::CompatibilityError, ArgumentError
        raise Error, 'Malformed safe data string.'
    end

    def bounded_string( value, maximum = MAX_BYTES )
        fail Error, 'Malformed safe data string.' if !value.is_a?( String )
        fail Error, 'Safe data string exceeds size limit.' if value.bytesize > maximum
        value
    end

    def exact_keys!( hash, keys )
        fail Error, 'Malformed safe data object.' if !hash.is_a?( Hash )
        fail Error, 'Malformed safe data object.' if hash.keys.sort != keys.sort
    end

    def count!( counter, depth )
        fail Error, 'Safe data exceeds depth limit.' if depth > MAX_DEPTH
        counter[0] += 1
        fail Error, 'Safe data exceeds item limit.' if counter[0] > MAX_ITEMS
    end

    def with_seen( object, seen )
        fail Error, 'Cyclic safe data is not supported.' if seen[object.object_id]
        seen[object.object_id] = true
        yield
    ensure
        seen.delete object.object_id
    end

    def tagged( type, data )
        {
            '$type' => type,
            'data'  => data
        }
    end

    extend self
end

end
end
