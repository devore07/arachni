=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'monitor'

module Arachni
class Data

# Stores and provides access to all logged {Issue}s.
#
# @author Tasos "Zapotek" Laskos <tasos.laskos@arachni-scanner.com>
class Issues
    include Support::Mixins::Observable

    # @!method on_new_pre_deduplication( &block )
    #   @param    [Block] block
    #       Block to be passed each issue passed to {#<<}.
    advertise :on_new_pre_deduplication
    advertise :on_new

    # @return   [Hash{Integer=>Issue}]
    #   Issues by their {Issue#digest}.
    attr_reader :collection

    # @return   [Set<Integer>]
    #   {Issue#digest}s.
    attr_reader :digests

    # @return   [Set<String>]
    #   Immutable evidence deduplication keys.
    attr_reader :deduplication_keys

    def initialize
        super

        # Stores all issues with Issue#digest as the key as a way to deduplicate.
        @collection = {}

        # We also use this Set for deduplication in case #do_not_store has been
        # called.
        @digests = Set.new
        @deduplication_keys = Set.new

        store
    end

    def statistics
        by_severity = Hash.new(0)
        each { |issue| by_severity[issue.severity.to_sym] += 1 }

        by_type = Hash.new(0)
        each { |issue| by_type[issue.name] += 1 }

        by_check = Hash.new(0)
        each { |issue| by_check[issue.check[:shortname]] += 1 }

        {
            total:       size,
            by_severity: by_severity,
            by_type:     by_type,
            by_check:    by_check
        }
    end

    # @note Defaults to `true`.
    #
    # @return   [Bool]
    #   `true` if {#<<} is configured to store issues, `false` otherwise.
    #
    # @see #<<
    def store?
        @store
    end

    # Enables issue storage via {#<<}.
    #
    # @see #store?
    # @see #<<
    def store
        @store = true
        self
    end

    # Disables issue storage via {#<<}.
    #
    # @see #store?
    # @see #<<
    def do_not_store
        @store = false
        self
    end

    # @return   [Array<Issue>]
    #   All logged issues.
    def all
        @collection.values
    end

    def each( &block )
        all.each( &block )
    end

    def map( &block )
        all.map( &block )
    end

    # @return   [Bool]
    #   `true` if `issue` is
    def include?( issue )
        @digests.include?( issue.digest ) ||
            @deduplication_keys.include?( issue.deduplication_key )
    end

    # @note Will deduplicate issues.
    #
    # @param    [Issue] issue
    #   Issue to push to the collection.
    # @return   [Issues]
    #   `self`
    def <<( issue )
        notify_on_new_pre_deduplication( issue )

        digest = issue.digest
        return self if @digests.include?( digest )

        deduplication_key = issue.deduplication_key
        return self if @deduplication_keys.include?( deduplication_key )

        @digests << digest
        @deduplication_keys << deduplication_key

        synchronize do
            notify_on_new( issue )

            if store?
                @collection[digest] = issue
            end
        end

        self
    end

    # @param    [Integer]   digest
    #   {Issue#digest}
    # @return   [Issue]
    def []( digest )
        @collection[digest]
    end

    # @return   [Array<Issue>]
    #   Sorted array of {Issue}s.
    def sort
        all.sort_by(&:severity).reverse
    end

    def first
        all.first
    end

    def last
        all.last
    end

    def any?
        @collection.any?
    end

    def empty?
        !any?
    end

    def size
        @collection.size
    end

    def dump( directory )
        FileUtils.mkdir_p( directory )

        @collection.each do |digest, issue|
            Support::SafeData.write(
                "#{directory}/issue_#{digest}",
                Arachni::RPC::Serializer.rpc_data( issue )
            )
        end

        Support::SafeData.write( "#{directory}/digests", digests )
        Support::SafeData.write(
            "#{directory}/deduplication_keys", deduplication_keys
        )
    end

    def self.load( directory )
        issues = new

        Dir["#{directory}/issue_*"].each do |issue_file|
            issue = Issue.from_rpc_data( Support::SafeData.read( issue_file ) )
            issues.collection[issue.digest] = issue
            issues.deduplication_keys << issue.deduplication_key
        end

        issues.digests.merge Support::SafeData.read( "#{directory}/digests" )
        keys_file = "#{directory}/deduplication_keys"
        if File.file?( keys_file )
            issues.deduplication_keys.merge Support::SafeData.read( keys_file )
        end

        issues
    end

    def ==( other )
        hash == other.hash
    end

    def hash
        [@digests, @deduplication_keys].hash
    end

    def clear
        @digests.clear
        @deduplication_keys.clear
        @collection.clear
        clear_observers
    end

end

end
end
