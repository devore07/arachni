=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'ipaddr'
require 'resolv'
require 'uri'

module Arachni

# Scan-owned target admission boundary.
class Policy

    MAX_DECISIONS = 10_000
    READ_METHODS = %i[get head options].freeze
    SAFE_ACTIVE_METHODS = (READ_METHODS + [:post]).freeze
    EVENT_BUDGETS = {
        redirects:          :redirect_limit,
        response_bytes:     :response_bytes_limit,
        decompressed_bytes: :decompression_bytes_limit,
        retries:            :retry_limit,
        browser_events:     :browser_event_limit
    }.freeze
    BYTE_BUDGETS = %i[response_bytes decompressed_bytes].freeze

    METADATA_RANGES = %w[
        100.100.100.200/32
        169.254.169.254/32
        169.254.170.2/32
    ].map { |range| IPAddr.new range }.freeze

    LINK_LOCAL_RANGES = %w[
        169.254.0.0/16
        fe80::/10
    ].map { |range| IPAddr.new range }.freeze

    NON_PUBLIC_RANGES = %w[
        0.0.0.0/8
        10.0.0.0/8
        100.64.0.0/10
        127.0.0.0/8
        172.16.0.0/12
        192.0.0.0/24
        192.0.2.0/24
        192.168.0.0/16
        198.18.0.0/15
        198.51.100.0/24
        203.0.113.0/24
        224.0.0.0/4
        240.0.0.0/4
        ::/128
        ::1/128
        2001:db8::/32
        fc00::/7
        ff00::/8
    ].map { |range| IPAddr.new range }.freeze

    Decision = Struct.new(
        :status, :reason, :source, :scheme, :host, :port, :addresses,
        keyword_init: true
    ) do
        def admitted?
            status == :admitted
        end

        def to_h
            {
                status:    status,
                reason:    reason,
                source:    source,
                scheme:    scheme,
                host:      host,
                port:      port,
                addresses: addresses
            }
        end
    end

    class Error < Arachni::Error
        attr_reader :decision

        def initialize( decision )
            @decision = decision
            super "Target admission #{decision.status}: #{decision.reason}"
        end
    end

    class Denied < Error
    end

    class Unreachable < Error
    end

    class Skipped < Error
    end

    class BudgetExceeded < Error
    end

    attr_accessor :resolver

    def initialize( options, resolver: nil, clock: nil )
        @options        = options
        @resolver       = resolver || ->( host ) { Resolv.getaddresses host }
        @clock          = clock || -> { Process.clock_gettime Process::CLOCK_MONOTONIC }
        @started_at     = @clock.call
        @decisions      = []
        @resolved_hosts = {}
        @counters       = Hash.new( 0 )
        @mutex          = Mutex.new
    end

    def authorize!( url, source: :http, redirect_from: nil )
        decision = decide( url, source: source, redirect_from: redirect_from )
        enforce record( decision )
    end

    def authorize_request!( url, method:, mutation: false, source: :http,
                            redirect_from: nil )
        target = decide(
            url, source: source, redirect_from: redirect_from
        )
        return enforce record( target ) if !target.admitted?

        request = @mutex.synchronize do
            decide_request target, url, method, mutation
        end
        enforce record( request )
    end

    def authorize_discovery!( url, source:, redirect_from: nil )
        target = decide(
            url, source: source, redirect_from: redirect_from
        )
        if target.admitted? && @options.policy.mode == :safe_active &&
            sensitive_path?( url )

            target = copy_decision target, :skipped, :sensitive_path
        end
        enforce record( target )
    end

    def authorize_browser_event!( url, source: :browser_event )
        target = decide( url, source: source )
        return enforce record( target ) if !target.admitted?

        event = @mutex.synchronize do
            if @options.policy.mode == :passive
                copy_decision target, :skipped, :passive_mutation
            elsif @options.policy.mode == :safe_active && sensitive_path?( url )
                copy_decision target, :skipped, :sensitive_path
            elsif duration_exhausted?
                copy_decision target, :budget_exhausted, :duration_budget
            elsif @counters[:mutations] >= @options.policy.mutation_limit
                copy_decision target, :budget_exhausted, :mutation_budget
            elsif event_budget_exhausted?( :browser_events, 1 )
                copy_decision target, :budget_exhausted, :browser_event_budget
            else
                @counters[:mutations] += 1
                @counters[:browser_events] += 1
                copy_decision target, :admitted, :browser_event_admitted
            end
        end
        enforce record( event )
    end

    def consume!( budget, amount = 1, url: nil, source: :policy )
        budget = budget.to_sym
        fail ArgumentError, "Unknown policy budget: #{budget}" \
            if !EVENT_BUDGETS.include?( budget )

        amount = Integer amount
        fail ArgumentError, 'Policy budget amount must be positive.' if amount <= 0

        consumed = @mutex.synchronize do
            if duration_exhausted?
                budget_decision :budget_exhausted, :duration_budget, source, url
            elsif event_budget_exhausted?( budget, amount )
                budget_decision(
                    :budget_exhausted, "#{budget}_budget".to_sym, source, url
                )
            else
                @counters[budget] += amount
                budget_decision(
                    :admitted, "#{budget}_admitted".to_sym, source, url
                )
            end
        end

        record consumed if !consumed.admitted? || !BYTE_BUDGETS.include?( budget )
        enforce consumed
    end

    def exhaust!( budget, url: nil, source: :policy )
        budget = budget.to_sym
        fail ArgumentError, "Unknown policy budget: #{budget}" \
            if !EVENT_BUDGETS.include?( budget )

        enforce record(
            budget_decision(
                :budget_exhausted, "#{budget}_budget".to_sym, source, url
            )
        )
    end

    def remaining( budget )
        option = EVENT_BUDGETS.fetch budget.to_sym
        @mutex.synchronize do
            [@options.policy.send( option ) - @counters[budget.to_sym], 0].max
        end
    end

    def decisions
        @mutex.synchronize { @decisions.dup.freeze }
    end

    def counters
        @mutex.synchronize { @counters.dup.freeze }
    end

    def manifest
        mode = @options.policy.mode
        budgets = OptionGroups::Policy::BUDGETS.keys.each_with_object({}) do |name, values|
            values[name] = @options.policy.send name
        end.freeze

        {
            version:         1,
            mode:            mode,
            methods:         methods_for( mode ).map(&:to_s).freeze,
            budgets:         budgets,
            sensitive_paths: @options.policy.sensitive_paths.dup.freeze
        }.freeze
    end

    def report
        {
            manifest:  manifest,
            counters:  counters,
            decisions: decisions.map(&:to_h)
        }
    end

    def decide( url, source: :http, redirect_from: nil )
        uri = Arachni::URI( url )
        if !uri
            parsed = ::URI.parse url.to_s
            reason = parsed.scheme && !%w[http https].include?( parsed.scheme ) ?
                :unsupported_scheme : :invalid_url
            return decision( :denied, reason, source )
        end

        scheme = uri.scheme.to_s.downcase
        host   = canonical_host uri.host
        port   = uri.port

        return decision( :denied, :unsupported_scheme, source, scheme, host, port ) \
            if !%w[http https].include?( scheme )
        return decision( :denied, :missing_host, source, scheme, host, port ) \
            if host.empty?

        if redirect_from
            from = Arachni::URI( redirect_from )
            return decision( :denied, :invalid_redirect_source, source,
                             scheme, host, port ) if !from
            return decision( :denied, :redirect_scheme_escape, source,
                             scheme, host, port ) \
                if from.scheme.to_s.downcase != scheme
            return decision( :denied, :redirect_host_escape, source,
                             scheme, host, port ) \
                if canonical_host( from.host ) != host
            return decision( :denied, :redirect_port_escape, source,
                             scheme, host, port ) if from.port != port
        end

        if (seed = Arachni::URI( @options.url ))
            return decision( :denied, :host_out_of_scope, source,
                             scheme, host, port ) if !host_allowed?( host, seed )
            return decision( :denied, :port_out_of_scope, source,
                             scheme, host, port ) if !port_allowed?( port, seed )
        end

        addresses = resolve host
        return decision( :unreachable, :dns_unresolved, source,
                         scheme, host, port ) if addresses.empty?

        if !ip_literal?( host )
            previous = @mutex.synchronize do
                @resolved_hosts[host] ||= addresses
            end
            return decision( :denied, :dns_rebinding, source,
                             scheme, host, port, addresses ) \
                if previous != addresses
        end

        addresses.each do |address|
            ip = IPAddr.new address
            return decision( :denied, :metadata_address, source,
                             scheme, host, port, addresses ) \
                if in_ranges?( ip, METADATA_RANGES )
            return decision( :denied, :link_local_address, source,
                             scheme, host, port, addresses ) \
                if in_ranges?( ip, LINK_LOCAL_RANGES )
            next if !in_ranges?( ip, NON_PUBLIC_RANGES )
            next if in_ranges?( ip, allowed_private_ranges )

            return decision( :denied, :private_address_not_allowed, source,
                             scheme, host, port, addresses )
        end

        decision( :admitted, :target_admitted, source,
                  scheme, host, port, addresses )
    rescue IPAddr::InvalidAddressError
        decision( :denied, :invalid_dns_answer, source, scheme, host, port )
    rescue Resolv::ResolvError, SocketError
        decision( :unreachable, :dns_unresolved, source, scheme, host, port )
    rescue ::URI::InvalidURIError
        decision( :denied, :invalid_url, source )
    end

    private

    def enforce( decision )
        return decision if decision.admitted?

        error = case decision.status
                    when :unreachable
                        Unreachable
                    when :skipped
                        Skipped
                    when :budget_exhausted
                        BudgetExceeded
                    else
                        Denied
                end
        raise error, decision
    end

    def decide_request( target, url, method, mutation )
        mode   = @options.policy.mode
        method = method.to_s.downcase.to_sym

        if mode == :passive
            return copy_decision( target, :skipped, :passive_mutation ) if mutation
            return copy_decision( target, :skipped, :passive_method ) \
                if !READ_METHODS.include?( method )
        elsif mode == :safe_active
            return copy_decision( target, :skipped, :destructive_method ) \
                if !SAFE_ACTIVE_METHODS.include?( method )
            return copy_decision( target, :skipped, :sensitive_path ) \
                if sensitive_path?( url )
        end

        return copy_decision( target, :budget_exhausted, :duration_budget ) \
            if duration_exhausted?
        return copy_decision( target, :budget_exhausted, :request_budget ) \
            if @counters[:requests] >= @options.policy.request_limit
        return copy_decision( target, :budget_exhausted, :mutation_budget ) \
            if mutation &&
                @counters[:mutations] >= @options.policy.mutation_limit
        return copy_decision( target, :budget_exhausted, :response_bytes_budget ) \
            if event_budget_exhausted?( :response_bytes, 1 )
        return copy_decision(
            target, :budget_exhausted, :decompressed_bytes_budget
        ) if event_budget_exhausted?( :decompressed_bytes, 1 )

        @counters[:requests] += 1
        @counters[:mutations] += 1 if mutation
        copy_decision target, :admitted, :request_admitted
    end

    def duration_exhausted?
        @clock.call - @started_at >= @options.policy.duration_limit
    end

    def event_budget_exhausted?( budget, amount )
        @counters[budget] + amount >
            @options.policy.send( EVENT_BUDGETS.fetch( budget ) )
    end

    def budget_decision( status, reason, source, url )
        uri = Arachni::URI( url )
        return decision( status, reason, source ) if !uri

        decision(
            status, reason, source, uri.scheme.to_s.downcase,
            canonical_host( uri.host ), uri.port
        )
    end

    def copy_decision( original, status, reason )
        decision(
            status, reason, original.source, original.scheme, original.host,
            original.port, original.addresses
        )
    end

    def methods_for( mode )
        return READ_METHODS if mode == :passive
        return SAFE_ACTIVE_METHODS if mode == :safe_active
        [:any]
    end

    def sensitive_path?( url )
        path = ::URI::DEFAULT_PARSER.unescape( Arachni::URI( url ).path.to_s )
        @options.policy.sensitive_paths.any? do |prefix|
            prefix == '/' || path == prefix || path.start_with?( "#{prefix}/" )
        end
    end

    def decision( status, reason, source, scheme = nil, host = nil, port = nil,
                  addresses = [] )
        Decision.new(
            status:    status,
            reason:    reason,
            source:    source.to_s.byteslice( 0, 64 ).freeze,
            scheme:    scheme,
            host:      host,
            port:      port,
            addresses: addresses.dup.freeze
        ).freeze
    end

    def record( decision )
        @mutex.synchronize do
            @decisions.shift if @decisions.size >= MAX_DECISIONS
            @decisions << decision
        end
        decision
    end

    def resolve( host )
        return [IPAddr.new( host ).to_s].freeze if ip_literal?( host )

        Array( resolver.call( host ) ).
            map { |address| IPAddr.new( address ).to_s }.
            uniq.sort.freeze
    end

    def canonical_host( host )
        host.to_s.downcase.sub( /\.\z/, '' )
    end

    def ip_literal?( host )
        !!IPAddr.new( host )
    rescue IPAddr::InvalidAddressError
        false
    end

    def host_allowed?( host, seed )
        seed_host = canonical_host seed.host
        return true if host == seed_host
        return false if !@options.scope.include_subdomains

        host.end_with?( ".#{seed_host}" )
    end

    def port_allowed?( port, seed )
        ([seed.port] + Array( @options.policy.allowed_ports )).include? port
    end

    def allowed_private_ranges
        Array( @options.policy.allowed_private_ranges ).map { |range| IPAddr.new range }
    end

    def in_ranges?( ip, ranges )
        ranges.any? do |range|
            range.ipv4? == ip.ipv4? && range.include?( ip )
        end
    end

end
end
