=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

module Arachni
module Reporter

# Read-only compatibility view over the canonical report artifact.
class Adapter

    # Frozen Hash which also supports the legacy attribute-style reader API.
    class Data < Hash
        def initialize( hash = {} )
            hash.each { |key, value| self[key.to_s] = Data.wrap( value ) }
            freeze
        end

        def self.wrap( value )
            case value
            when Hash
                new value
            when Array
                value.map { |item| wrap item }.freeze
            else
                value
            end
        end

        def []( key )
            super key.to_s
        end

        def fetch( key, *args, &block )
            super key.to_s, *args, &block
        end

        def key?( key )
            super key.to_s
        end
        alias :has_key? :key?
        alias :include? :key?
        alias :member? :key?

        def method( name = nil )
            return self[:method] if name.nil? && key?( :method )
            super name
        end

        def method_missing( name, *args )
            return self[name] if args.empty? && key?( name )
            super
        end

        def respond_to_missing?( name, include_private = false )
            key?( name ) || super
        end

        def print_transitions( printer, indent = '' )
            Array( self[:transitions] ).each do |transition|
                time = format( '%.4f', transition[:time].to_f )
                printer.call "#{indent}-- [#{time}s] #{transition[:event]} => " \
                    "#{transition[:element]}"
            end
        end

        def signature
            match = self[:source].to_s.match( /function\s*(.*?)\s*\{/m )
            match && match[1]
        end

        def arguments; self[:arguments]; end
        def line;      self[:line]; end
        def name;      self[:name]; end
        def source;    self[:source]; end

        def url
            self[:url]
        end

        def action
            self[:action] || url
        end

        def signature_arguments
            match = signature.to_s.match( /\((.*)\)/ )
            match && match[1].split( ',' ).map(&:strip)
        end

        def tainted_argument_value
            self[:function] && self[:function][:arguments] &&
                self[:function][:arguments][self[:tainted_argument_index]]
        end

        def tainted_argument_name
            self[:function] && self[:function].signature_arguments &&
                self[:function].signature_arguments[self[:tainted_argument_index]]
        end

        def to_s
            if key?( :method ) && key?( :url )
                lines = ["#{self[:method].to_s.upcase} #{self[:url]}"]
                (self[:headers] || {}).each { |name, value| lines << "#{name}: #{value}" }
                lines << self[:effective_body].to_s if self[:effective_body]
                return lines.join "\n"
            end

            if key?( :code ) && key?( :headers )
                lines = ["HTTP #{self[:code]}"]
                self[:headers].each { |name, value| lines << "#{name}: #{value}" }
                lines << self[:body].to_s if self[:body]
                return lines.join "\n"
            end

            super
        end
    end

    # Legacy presentation API backed only by an immutable finding.
    class FindingView < Data
        def initialize( data )
            @finding_data = data
            rule = data['rule']
            @check = Data.new(
                'name'        => rule['name'],
                'description' => rule['description'],
                'author'      => rule['author'],
                'version'     => rule['version'],
                'shortname'   => rule['id']
            )
            super data
        end

        def id;                  self[:id]; end
        def deduplication_key;   self[:deduplication_key]; end
        def digest;              self[:legacy_digest]; end
        def name;                self[:rule][:name]; end
        def description;         self[:rule][:description]; end
        def remedy_guidance;     self[:rule][:remediation][:guidance]; end
        def remedy_code;         self[:rule][:remediation][:code]; end
        def references;          self[:rule][:references]; end
        def tags;                self[:rule][:tags]; end
        def severity;            self[:severity]; end
        def confidence;          self[:confidence]; end
        def check;               @check; end
        def vector;              self[:evidence][:vector]; end
        def request;             page[:request]; end
        def response;            page[:response]; end
        def page;                self[:evidence][:page]; end
        def referring_page;      self[:evidence][:referring_page]; end
        def signature;           self[:evidence][:signature]; end
        def proof;               self[:evidence][:proof]; end
        def remarks;             self[:evidence][:remarks]; end
        def affected_input_name; self[:affected][:input][:name]; end
        def affected_input_value; self[:affected][:input][:value]; end
        def replay_request;      self[:replay][:request]; end
        def platform_type;       self[:platform][:type]; end
        def platform_name;       self[:platform][:name]; end

        def cwe
            self[:mappings][:cwe].first
        end

        def cwe_url
            "http://cwe.mitre.org/data/definitions/#{cwe}.html" if cwe
        end

        def active?
            self[:affected][:operation][:kind] == 'active'
        end

        def passive?
            !active?
        end

        def trusted
            self[:trusted]
        end

        def trusted?
            trusted
        end

        def untrusted?
            !trusted?
        end

        def to_h
            @finding_data
        end
        alias :to_hash :to_h

        def hash
            deduplication_key.hash
        end
    end

    attr_reader :artifact, :issues

    def initialize( artifact )
        @artifact = artifact
        @data     = Data.new artifact.to_h
        @issues   = artifact.findings.map { |finding| FindingView.new finding }.freeze
        @issues_by_digest = @issues.each_with_object({}) do |finding, by_digest|
            by_digest[finding.digest] = finding
        end.freeze
        freeze
    end

    def []( key )
        @data[key]
    end

    def options
        @data[:options]
    end

    def plugins
        @data[:plugins]
    end

    def sitemap
        @data[:sitemap]
    end

    def url
        options[:url]
    end

    def issues_by_check( check )
        @issues.select { |finding| finding.check[:shortname] == check.to_s }
    end

    def issue_by_digest( digest )
        @issues_by_digest[digest]
    end

    def to_h
        artifact.to_h
    end
    alias :to_hash :to_h

    def method_missing( name, *args )
        return @data[name] if args.empty? && @data.key?( name )
        super
    end

    def respond_to_missing?( name, include_private = false )
        @data.key?( name ) || super
    end
end

end
end
