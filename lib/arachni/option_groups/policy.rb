=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'ipaddr'

module Arachni::OptionGroups

# Target-admission and scan-safety policy options.
class Policy < Arachni::OptionGroup

    MODES = %i[passive safe_active invasive].freeze

    BUDGETS = {
        request_limit:             10_000,
        mutation_limit:             5_000,
        concurrency_limit:             10,
        redirect_limit:                 5,
        response_bytes_limit:      50_000_000,
        decompression_bytes_limit: 100_000_000,
        retry_limit:                     5,
        browser_event_limit:        1_000,
        duration_limit:             3_600
    }.freeze

    attr_accessor :mode
    attr_accessor :allowed_private_ranges
    attr_accessor :allowed_ports
    attr_accessor :sensitive_paths
    BUDGETS.each_key { |budget| attr_accessor budget }

    set_defaults({
        mode:                   :safe_active,
        allowed_private_ranges: [],
        allowed_ports:          [],
        sensitive_paths:        []
    }.merge( BUDGETS ))

    def mode=( mode )
        mode = defaults[:mode] if mode.nil?
        @mode = mode.to_s.tr( '-', '_' ).to_sym
    end

    def allowed_private_ranges=( ranges )
        @allowed_private_ranges = Array( ranges ).map(&:to_s)
    end

    def allowed_ports=( ports )
        @allowed_ports = Array( ports ).map(&:to_i).uniq.sort
    end

    def sensitive_paths=( paths )
        @sensitive_paths = Array( paths ).map do |path|
            path = path.to_s
            path == '/' ? path : path.sub( %r{/+\z}, '' )
        end.uniq.sort
    end

    BUDGETS.each_key do |budget|
        define_method "#{budget}=" do |value|
            value = defaults[budget] if value.nil?
            instance_variable_set "@#{budget}", value.to_i
        end
    end

    def validate
        errors = {}

        errors[:mode] = mode if !MODES.include?( mode )

        invalid_ranges = allowed_private_ranges.reject do |range|
            begin
                IPAddr.new range
                true
            rescue IPAddr::InvalidAddressError
                false
            end
        end
        errors[:allowed_private_ranges] = invalid_ranges if invalid_ranges.any?

        invalid_ports = allowed_ports.reject { |port| port.between?( 1, 65_535 ) }
        errors[:allowed_ports] = invalid_ports if invalid_ports.any?

        invalid_paths = sensitive_paths.reject { |path| path.start_with?( '/' ) }
        errors[:sensitive_paths] = invalid_paths if invalid_paths.any?

        BUDGETS.each_key do |budget|
            value = send budget
            errors[budget] = value if value <= 0
        end

        errors
    end

    def to_rpc_data
        super.merge( 'mode' => mode.to_s )
    end

end
end
