=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'ostruct'
require 'arachni/rpc'
require_relative '../serializer'
require_relative '../../trusted_local'

module Arachni
module RPC
class Server

# RPC server class
#
# @private
# @author Tasos "Zapotek" Laskos <tasos.laskos@arachni-scanner.com>
class Base < Server

    # @param    [Arachni::Options]   options
    #   Relevant options:
    #
    #     * {OptionGroups::RPC#server_address}
    #     * {OptionGroups::RPC#server_port}
    #     * {OptionGroups::RPC#server_socket}
    #     * {OptionGroups::RPC#ssl_ca}
    #     * {OptionGroups::RPC#client_ssl_private_key}
    #     * {OptionGroups::RPC#client_ssl_certificate}
    # @param    [String]    token
    #   Optional authentication token.
    def initialize( options, token = nil )
        TrustedLocal.require! 'Legacy RPC/distributed execution'

        if options.is_a?( Hash )
            original_options = options
            options     = OpenStruct.new
            options.rpc = OpenStruct.new( original_options )
        end

        super(
            serializer: Serializer,
            host:       options.rpc.server_address,
            port:       options.rpc.server_port,
            socket:     options.rpc.server_socket,
            token:      Support::Secrets.resolve( token ),
            ssl_ca:     options.rpc.ssl_ca,
            ssl_pkey:   Support::Secrets.resolve(
                options.rpc.server_ssl_private_key
            ),
            ssl_cert:   options.rpc.server_ssl_certificate
        )

        formatter = logger.formatter || Logger::Formatter.new
        logger.formatter = proc do |*arguments|
            Support::Secrets.redact formatter.call( *arguments )
        end
    end

    def start
        super
        @ready = true
    end

    def ready?
        @ready ||= false
    end

end

end
end
end
