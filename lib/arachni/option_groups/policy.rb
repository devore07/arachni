=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'ipaddr'

module Arachni::OptionGroups

# Target-admission policy options.
class Policy < Arachni::OptionGroup

    attr_accessor :allowed_private_ranges
    attr_accessor :allowed_ports

    set_defaults(
        allowed_private_ranges: [],
        allowed_ports:          []
    )

    def allowed_private_ranges=( ranges )
        @allowed_private_ranges = Array( ranges ).map(&:to_s)
    end

    def allowed_ports=( ports )
        @allowed_ports = Array( ports ).map(&:to_i).uniq.sort
    end

    def validate
        errors = {}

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

        errors
    end

end
end
