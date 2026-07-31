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

    attr_reader :decisions
    attr_accessor :resolver

    def initialize( options, resolver: nil )
        @options        = options
        @resolver       = resolver || ->( host ) { Resolv.getaddresses host }
        @decisions      = []
        @resolved_hosts = {}
        @mutex          = Mutex.new
    end

    def authorize!( url, source: :http, redirect_from: nil )
        decision = decide( url, source: source, redirect_from: redirect_from )
        record decision

        return decision if decision.admitted?
        raise Unreachable, decision if decision.status == :unreachable
        raise Denied, decision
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
