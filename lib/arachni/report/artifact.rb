=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'json'
require 'set'

module Arachni
class Report

# Versioned, immutable, primitive-only report artifact shared by all reporters.
class Artifact
    SCHEMA_VERSION = 1
    SCHEMA_FILE    = File.expand_path( 'schema.json', __dir__ )

    class SchemaError < Arachni::Error
    end

    attr_reader :data

    def self.from_report( report )
        data = report.to_h false
        data[:artifact_type]  = 'arachni-report'
        data[:schema_version] = SCHEMA_VERSION
        data[:findings] = report.issues.map(&:finding).
            sort_by(&:deduplication_key).map(&:to_h)
        new data
    end

    def self.validate!( data )
        validate_node primitive( data ), schema
        true
    end

    def initialize( data )
        @data = self.class.send( :canonical, self.class.send( :primitive, data ) )
        self.class.validate! @data
        self.class.send( :deep_freeze, @data )
        freeze
    end
    private_class_method :new

    def []( key )
        @data[key.to_s]
    end

    def findings
        @data['findings']
    end

    def to_h
        @data
    end
    alias :to_hash :to_h

    def pretty_json
        ::JSON.pretty_generate @data
    end

    class << self
        private

        def schema
            @schema ||= ::JSON.parse(
                IO.binread( SCHEMA_FILE ),
                create_additions: false,
                max_nesting:      64
            )
        end

        def validate_node( value, contract, root = schema, path = '$' )
            if contract['$ref']
                target = contract['$ref'].delete_prefix( '#/' ).split( '/' ).
                    inject( root ) { |node, key| node.fetch key }
                return validate_node value, target, root, path
            end

            types = Array contract['type']
            if types.any? && !types.any? { |type| valid_type?( value, type ) }
                fail SchemaError, "#{path} must be #{types.join( ' or ' )}."
            end

            if contract.key?( 'const' ) && value != contract['const']
                fail SchemaError, "#{path} must equal #{contract['const'].inspect}."
            end
            if contract['enum'] && !contract['enum'].include?( value )
                fail SchemaError, "#{path} is not an allowed value."
            end

            if value.is_a?( Hash )
                Array( contract['required'] ).each do |key|
                    fail SchemaError, "#{path}.#{key} is required." if !value.key?( key )
                end

                properties = contract['properties'] || {}
                value.each do |key, child|
                    child_contract = properties[key]
                    if !child_contract && contract['additionalProperties'] == false
                        fail SchemaError, "#{path}.#{key} is not allowed."
                    end
                    validate_node child, child_contract, root, "#{path}.#{key}" \
                        if child_contract
                end
            elsif value.is_a?( Array ) && contract['items']
                value.each_with_index do |child, index|
                    validate_node child, contract['items'], root, "#{path}[#{index}]"
                end
                if contract['minItems'] && value.size < contract['minItems']
                    fail SchemaError, "#{path} has too few items."
                end
            elsif value.is_a?( String )
                if contract['minLength'] && value.size < contract['minLength']
                    fail SchemaError, "#{path} is too short."
                end
                if contract['pattern'] && value !~ Regexp.new( contract['pattern'] )
                    fail SchemaError, "#{path} does not match its pattern."
                end
            end

            true
        end

        def valid_type?( value, type )
            case type
            when 'object'  then value.is_a? Hash
            when 'array'   then value.is_a? Array
            when 'string'  then value.is_a? String
            when 'integer' then value.is_a? Integer
            when 'number'  then value.is_a? Numeric
            when 'boolean' then value == true || value == false
            when 'null'    then value.nil?
            else false
            end
        end

        def primitive( object )
            case object
            when Hash
                object.each_with_object({}) do |(key, value), converted|
                    converted[key.to_s] = primitive value
                end
            when Array
                object.map { |item| primitive item }
            when Set
                object.map { |item| primitive item }.
                    sort_by { |item| ::JSON.generate canonical( item ) }
            when Symbol
                object.to_s
            when String
                object.dup
            when Numeric, TrueClass, FalseClass, NilClass
                object
            else
                primitive object.respond_to?( :to_h ) ? object.to_h : object.to_s
            end
        end

        def canonical( object )
            case object
            when Hash
                object.keys.sort.each_with_object({}) do |key, sorted|
                    sorted[key] = canonical object[key]
                end
            when Array
                object.map { |item| canonical item }
            else
                object
            end
        end

        def deep_freeze( object )
            case object
            when Hash
                object.each do |key, value|
                    key.freeze
                    deep_freeze value
                end
            when Array
                object.each { |value| deep_freeze value }
            end
            object.freeze
        end
    end
end

end
end
