=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'digest'
require 'json'

module Arachni

# Immutable, versioned representation of an {Issue} and its evidence.
class Finding
    SCHEMA_VERSION = 1
    CONFIDENCES    = %w[low medium high].freeze

    attr_reader :deduplication_key

    def self.from_issue( issue )
        check      = issue.check || {}
        mappings   = check[:mappings] || check['mappings'] || {}
        page       = page_snapshot issue.page
        request    = page['request'] || {}
        method     = request[:method] ||
            request['method'] ||
            (issue.vector.respond_to?( :method ) ? issue.vector.method : nil)
        input_name = issue.vector.respond_to?( :affected_input_name ) ?
            issue.vector.affected_input_name : nil
        input_value = issue.vector.respond_to?( :affected_input_value ) ?
            issue.vector.affected_input_value : nil
        operation  = {
            'kind'   => issue.active? ? 'active' : 'passive',
            'method' => method.to_s,
            'url'    => issue.vector.action.to_s
        }

        new(
            'schema_version' => SCHEMA_VERSION,
            'rule'           => {
                'id'          => check[:shortname].to_s,
                'name'        => issue.name,
                'version'     => check[:version].to_s,
                'author'      => check[:author],
                'description' => issue.description,
                'remediation' => {
                    'guidance' => issue.remedy_guidance,
                    'code'     => issue.remedy_code
                },
                'references'  => issue.references || {},
                'tags'        => Array( issue.tags )
            },
            'severity'        => issue.severity.to_s,
            'confidence'      => confidence_for( issue, check ),
            'trusted'         => issue.trusted?,
            'platform'        => {
                'type' => issue.platform_type,
                'name' => issue.platform_name
            },
            'mappings'        => {
                'cwe'   => [issue.cwe].compact,
                'owasp' => mapping( mappings, :owasp ),
                'wstg'  => mapping( mappings, :wstg ),
                'asvs'  => mapping( mappings, :asvs )
            },
            'affected'        => {
                'operation' => operation,
                'input'     => {
                    'name'  => input_name,
                    'value' => input_value,
                    'type'  => issue.vector.type.to_s
                }
            },
            'evidence'        => {
                'proof'          => issue.proof,
                'signature'      => issue.signature,
                'vector'         => issue.vector.to_h,
                'page'           => page,
                'referring_page' => page_snapshot( issue.referring_page ),
                'remarks'        => issue.remarks
            },
            'replay'          => {
                'rule_id'             => check[:shortname].to_s,
                'affected_input_name' => input_name,
                'request'             => {
                    'method'     => operation['method'],
                    'url'        => request[:url] || request['url'] || operation['url'],
                    'headers'    => request[:headers] || request['headers'] || {},
                    'body'       => request[:effective_body] ||
                        request['effective_body'] || request[:body] || request['body'],
                    'parameters' => request[:parameters] ||
                        request['parameters'] || {}
                }
            },
            'redaction'       => { 'status' => 'applied' },
            'legacy_digest'   => issue.digest
        )
    end

    def self.from_rpc_data( data )
        new data
    end

    def initialize( data )
        data = self.class.send(
            :primitive, Support::Secrets.redact( data )
        )
        data.delete 'id'
        data.delete 'deduplication_key'

        @deduplication_key = self.class.send( :key_for, data ).freeze
        data['id']                  = @deduplication_key
        data['deduplication_key']   = @deduplication_key
        @data = self.class.send( :deep_freeze, data )
        freeze
    end

    def []( key )
        @data[key.to_s]
    end

    def rule_id
        @data['rule']['id']
    end

    # Minimum redacted request context required to prepare a controlled recheck.
    def replay_request
        @data['replay']['request']
    end

    def to_h
        @data
    end
    alias :to_hash :to_h
    alias :to_rpc_data :to_h

    def ==( other )
        other.is_a?( self.class ) && to_h == other.to_h
    end
    alias :eql? :==

    def hash
        deduplication_key.hash
    end

    class << self
        private

        def confidence_for( issue, check )
            value = (check[:confidence] || check['confidence']).to_s.downcase
            return value if CONFIDENCES.include?( value )

            issue.trusted? ? 'high' : 'low'
        end

        def mapping( mappings, name )
            Array( mappings[name] || mappings[name.to_s] ).
                compact.map(&:to_s).uniq.sort
        end

        def page_snapshot( page )
            return {} if !page

            dom = page.dom.to_h
            dom.delete :skip_states
            {
                'body'     => page.body,
                'request'  => page.request && page.request.to_h,
                'response' => page.response && page.response.to_h,
                'dom'      => dom
            }
        end

        def key_for( data )
            evidence = data['evidence'] || {}
            operation = data.dig( 'affected', 'operation' ) || {}
            input     = data.dig( 'affected', 'input' ) || {}
            active    = operation['kind'] == 'active'
            material = {
                'rule_id'    => data.dig( 'rule', 'id' ),
                'kind'       => operation['kind'],
                'method'     => active ? operation['method'] : nil,
                'url'        => operation['url'].to_s.split( /[?#]/, 2 ).first,
                'input_name' => input['name'],
                'proof'      => active ? nil : evidence['proof'],
                'signature'  => evidence['signature']
            }
            Digest::SHA256.hexdigest ::JSON.generate( canonical( material ) )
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
                converted = object.respond_to?( :to_h ) ? object.to_h : object.to_s
                primitive converted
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
