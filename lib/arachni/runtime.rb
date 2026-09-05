=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

module Arachni

require_relative 'policy'

# Owns the mutable resources for one scan.
class Runtime
    include Utilities

    THREAD_KEY = :arachni_runtime

    attr_reader :options
    attr_reader :data
    attr_reader :state
    attr_reader :http
    attr_reader :policy
    attr_reader :owned_paths
    attr_reader :signature_cache
    attr_reader :browser_asset_domains
    attr_reader :browser_events
    attr_reader :random_seed
    attr_accessor :browser_cluster
    attr_accessor :platform_store
    attr_accessor :snapshot_location
    attr_accessor :snapshot_metadata

    def self.current
        Thread.current[THREAD_KEY]
    end

    def initialize( options )
        @options     = options
        @owned_paths = Set.new
        @browser_asset_domains = Set.new
        @browser_events = []
        @browser_events_mutex = Mutex.new
        @random_seed = generate_token
        @signature_cache = {
            match: Support::Cache::LeastRecentlyPushed.new( 10_000 )
        }
        @policy = Policy.new options

        activate do
            @data  = Data::Store.new
            @state = State::Store.new
            @http  = HTTP::Client.send :new
        end
    end

    def activate
        previous = self.class.current
        Thread.current[THREAD_KEY] = self
        yield
    ensure
        Thread.current[THREAD_KEY] = previous
    end

    def processes
        require_relative 'processes/manager' if !defined?( Processes::Manager )
        @processes ||= activate { Processes::Manager.send :new, self }
    end

    def instances
        require_relative 'processes/instances' if !defined?( Processes::Instances )
        @instances ||= activate { Processes::Instances.send :new }
    end

    def record_browser_event( event )
        @browser_events_mutex.synchronize do
            @browser_events << event
            @browser_events.shift while
                @browser_events.size > options.policy.browser_event_limit
        end
        event
    end

    def browser_events
        @browser_events_mutex.synchronize { @browser_events.map(&:dup).freeze }
    end

    def own_path( path )
        root      = File.expand_path options.paths.tmpdir
        candidate = File.expand_path path
        prefix    = root == '/' ? '/' : "#{root}/"

        if candidate == root || !candidate.start_with?( prefix )
            fail ArgumentError, 'Runtime paths must be inside the temporary directory.'
        end

        owned_paths << candidate
        candidate
    end

    def release_path( path )
        candidate = File.expand_path path
        return false if !owned_paths.delete? candidate

        FileUtils.rm_rf candidate
        true
    end

    def clean_up
        return activate { clean_up } if self.class.current != self

        http.abort

        if browser_cluster
            exception_jail( false ) { browser_cluster.shutdown }
            self.browser_cluster = nil
        end

        exception_jail( false ) { @instances.stop_all } if @instances
        exception_jail( false ) { @processes.stop_all } if @processes
        data.framework.page_queue.clear
        data.framework.url_queue.clear
        data.framework.rpc.clear
        @browser_events_mutex.synchronize { @browser_events.clear }
        owned_paths.to_a.reverse_each { |path| release_path path }
        true
    end
end
end
