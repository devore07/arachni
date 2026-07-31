=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'base64'
require 'psych'

module Arachni
module Support

# Bounded YAML parsing for configuration data. It decodes the Psych syntax tree
# directly so YAML tags and aliases can never instantiate Ruby objects.
module SafeYAML
    MAX_BYTES        = 1 * 1024 * 1024
    MAX_SCALAR_BYTES = 256 * 1024
    MAX_NODES        = 20_000
    MAX_DEPTH        = 64
    MAX_DOCUMENTS    = 256
    MAX_SYMBOL_BYTES = 256
    MAX_KEY_BYTES    = 4 * 1024

    class Error < StandardError
    end

    class Decoder
        MAP_TAG    = 'tag:yaml.org,2002:map'
        SEQUENCE_TAG = 'tag:yaml.org,2002:seq'
        SCALAR_TAGS = %w(str null bool int float binary).each_with_object({}) do |name, tags|
            tags["tag:yaml.org,2002:#{name}"] = name
        end.merge( '!binary' => 'binary' ).freeze

        def initialize
            @nodes = 0
        end

        def stream( node )
            fail Error, 'Invalid YAML stream.' if !node.is_a?( ::Psych::Nodes::Stream )
            fail Error, 'YAML document limit exceeded.' if node.children.size > MAX_DOCUMENTS

            node.children.map do |document|
                fail Error, 'Invalid YAML document.' if !document.is_a?( ::Psych::Nodes::Document )
                decode document.root, 0
            end
        end

        private

        def decode( node, depth )
            count! depth

            case node
            when ::Psych::Nodes::Mapping
                mapping node, depth
            when ::Psych::Nodes::Sequence
                sequence node, depth
            when ::Psych::Nodes::Scalar
                scalar node
            when ::Psych::Nodes::Alias
                fail Error, 'YAML aliases are not supported.'
            else
                fail Error, 'Unsupported YAML structure.'
            end
        end

        def mapping( node, depth )
            validate_collection! node, MAP_TAG
            fail Error, 'Malformed YAML mapping.' if node.children.size.odd?

            seen = {}
            node.children.each_slice( 2 ).each_with_object({}) do |(key_node, value_node), hash|
                key = decode key_node, depth + 1
                if !key.is_a?( String ) && !key.is_a?( Symbol )
                    fail Error, 'YAML mapping keys must be strings or symbols.'
                end

                normalized = key.to_s
                fail Error, 'YAML mapping key limit exceeded.' if normalized.bytesize > MAX_KEY_BYTES
                fail Error, 'YAML merge keys are not supported.' if normalized == '<<'
                fail Error, 'Duplicate YAML mapping key.' if seen[normalized]

                seen[normalized] = true
                hash[key] = decode value_node, depth + 1
            end
        end

        def sequence( node, depth )
            validate_collection! node, SEQUENCE_TAG
            node.children.map { |child| decode child, depth + 1 }
        end

        def scalar( node )
            fail Error, 'YAML anchors are not supported.' if node.anchor
            fail Error, 'YAML scalar limit exceeded.' if node.value.to_s.bytesize > MAX_SCALAR_BYTES

            if node.tag
                type = SCALAR_TAGS[node.tag]
                fail Error, 'Unsupported YAML tag; migrate this file to primitive values.' if !type
                return tagged_scalar type, node.value.to_s
            end

            return node.value.to_s if !node.plain
            implicit_scalar node.value.to_s
        end

        def tagged_scalar( type, value )
            case type
            when 'str'
                value
            when 'null'
                nil
            when 'bool'
                boolean value
            when 'int'
                integer value
            when 'float'
                float value
            when 'binary'
                binary value
            end
        end

        def implicit_scalar( value )
            return nil if value.empty? || value == '~' || value.match?( /\Anull\z/i )
            return boolean value if value.match?( /\A(?:true|false)\z/i )
            return integer value if integer?( value )
            return float value if float?( value )
            if value.match?( /\A:[A-Za-z_][A-Za-z0-9_]*[!?=]?\z/ )
                fail Error, 'YAML symbol limit exceeded.' if value.bytesize > MAX_SYMBOL_BYTES
                return value[1..-1].to_sym
            end

            value
        end

        def boolean( value )
            return true if value.match?( /\Atrue\z/i )
            return false if value.match?( /\Afalse\z/i )

            fail Error, 'Invalid YAML boolean.'
        end

        def integer?( value )
            value.match?( /\A[-+]?(?:0x[0-9a-f_]+|0o?[0-7_]+|0b[01_]+|[0-9][0-9_]*)\z/i )
        end

        def integer( value )
            clean = value.delete( '_' )
            sign  = clean.start_with?( '-', '+' ) ? clean.slice!( 0 ) : ''

            radix = if clean.start_with?( '0x', '0X' )
                clean = clean[2..-1]
                16
            elsif clean.start_with?( '0b', '0B' )
                clean = clean[2..-1]
                2
            elsif clean.start_with?( '0o', '0O' )
                clean = clean[2..-1]
                8
            else
                10
            end

            Integer( "#{sign}#{clean}", radix )
        rescue ArgumentError
            fail Error, 'Invalid YAML integer.'
        end

        def float?( value )
            value.match?( /\A[-+]?(?:\.inf|\.nan)\z/i ) ||
                value.match?( /\A[-+]?(?:[0-9][0-9_]*)?(?:\.[0-9_]+)(?:e[-+]?[0-9]+)?\z/i ) ||
                value.match?( /\A[-+]?[0-9][0-9_]*e[-+]?[0-9]+\z/i )
        end

        def float( value )
            clean = value.delete( '_' )
            return Float::INFINITY if clean.match?( /\A\+?\.inf\z/i )
            return -Float::INFINITY if clean.match?( /\A-\.inf\z/i )
            return Float::NAN if clean.match?( /\A[-+]?\.nan\z/i )

            Float clean
        rescue ArgumentError
            fail Error, 'Invalid YAML float.'
        end

        def binary( value )
            encoded = value.gsub( /[ \t\r\n]/, '' )
            fail Error, 'Invalid YAML binary scalar.' if !encoded.match?( /\A[A-Za-z0-9+\/]*={0,2}\z/ )

            ::Base64.strict_decode64 encoded
        rescue ArgumentError
            fail Error, 'Invalid YAML binary scalar.'
        end

        def validate_collection!( node, standard_tag )
            fail Error, 'YAML anchors are not supported.' if node.anchor
            return if !node.tag || node.tag == standard_tag

            fail Error, 'Unsupported YAML tag; migrate this file to primitive values.'
        end

        def count!( depth )
            fail Error, 'YAML nesting limit exceeded.' if depth > MAX_DEPTH
            @nodes += 1
            fail Error, 'YAML collection limit exceeded.' if @nodes > MAX_NODES
        end
    end

    def self.load( data )
        documents = load_stream data
        return nil if documents.empty?
        fail Error, 'Expected one YAML document.' if documents.size != 1

        documents.first
    end

    def self.load_stream( data )
        data = data.to_s
        fail Error, 'YAML input limit exceeded.' if data.bytesize > MAX_BYTES

        Decoder.new.stream ::Psych.parse_stream( data )
    rescue ::Psych::SyntaxError => e
        fail Error, "Invalid YAML syntax at line #{e.line}, column #{e.column}."
    end

    def self.load_file( path )
        documents = load_stream_file path
        return nil if documents.empty?
        fail Error, 'Expected one YAML document.' if documents.size != 1

        documents.first
    end

    def self.load_stream_file( path )
        expected = File.lstat path
        fail Error, 'YAML input must be a regular file.' if !expected.file?
        fail Error, 'YAML input limit exceeded.' if expected.size > MAX_BYTES

        data = File.open( path, 'rb' ) do |file|
            actual = file.stat
            if !actual.file? || actual.dev != expected.dev || actual.ino != expected.ino
                fail Error, 'YAML input changed while opening.'
            end

            file.read MAX_BYTES + 1
        end

        load_stream data
    rescue SystemCallError => e
        fail Error, "Cannot read YAML input: #{e.class}."
    end
end

# Central bounds and diagnostics for regular expressions built from
# configuration, RPC, or command-line values.
module SafeRegexp
    MAX_SOURCE_BYTES = 4 * 1024

    class Error < StandardError
    end

    def self.compile( value, options = 0 )
        if value.is_a?( ::Regexp )
            fail Error, 'Regular expression limit exceeded.' if value.source.bytesize > MAX_SOURCE_BYTES
            return value
        end

        source = value.to_s
        fail Error, 'Regular expression limit exceeded.' if source.bytesize > MAX_SOURCE_BYTES
        fail Error, 'Regular expression contains a null byte.' if source.include?( "\0" )

        ::Regexp.new source, Integer( options )
    rescue ::RegexpError, ArgumentError, TypeError
        fail Error, 'Invalid regular expression.'
    end
end

end
end
