=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

module Ethon
class Easy

unless Curl.easy_options( nil ).include?( :request_target )
    Ethon::Curls::Options.option :easy, :request_target, :string, 266
end

module Options
    def request_target=( value )
        Curl.set_option( :request_target, value, handle )
        value
    end
end

module Callbacks
    def debug_callback
        @debug_callback ||= proc do |handle, type, data, size, udata|
            # We only care about these so that we can have access to raw
            # HTTP request traffic for reporting/debugging purposes.
            next if type != :header_out && type != :data_out

            message = data.read_string( size )
            @debug_info.add type, message
            0
        end
    end
end
end
end
