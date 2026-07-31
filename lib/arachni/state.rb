=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

module Arachni

# Stores and provides access to the state of the system.
#
# @author Tasos "Zapotek" Laskos <tasos.laskos@arachni-scanner.com>
class State

    # {State} error namespace.
    #
    # All {State} errors inherit from and live under it.
    #
    # @author Tasos "Zapotek" Laskos <tasos.laskos@arachni-scanner.com>
    class Error < Arachni::Error
    end

    require_relative 'state/options'
    require_relative 'state/plugins'
    require_relative 'state/audit'
    require_relative 'state/element_filter'
    require_relative 'state/framework'
    require_relative 'state/http'

    # Per-runtime state storage.
    class Store
        ATTRIBUTES =
            [:options, :http, :plugins, :audit, :element_filter, :framework].freeze

        attr_accessor *ATTRIBUTES

        def initialize
            reset
        end

        def reset
            @http           = HTTP.new
            @plugins        = Plugins.new
            @options        = Options.new
            @audit          = Audit.new
            @element_filter = ElementFilter.new
            @framework      = Framework.new
            self
        end

        def statistics
            each.each_with_object({}) do |(attribute, value), stats|
                stats[attribute] = value.statistics
            end
        end

        def dump( directory )
            FileUtils.mkdir_p directory
            each { |name, state| state.dump "#{directory}/#{name}/" }
            directory
        end

        def load( directory )
            each do |name, state|
                send "#{name}=", state.class.load( "#{directory}/#{name}/" )
            end
            self
        end

        def clear
            each { |_, state| state.clear }
            self
        end

        private

        def each
            return enum_for __method__ if !block_given?
            ATTRIBUTES.each { |attribute| yield attribute, send( attribute ) }
        end
    end

    class <<self
        def store
            if defined?( Arachni::Runtime ) && Arachni::Runtime.current
                return Arachni::Runtime.current.state
            end

            @store ||= Store.new
        end

        Store::ATTRIBUTES.each do |attribute|
            define_method( attribute ) { store.send attribute }
            define_method( "#{attribute}=" ) { |value| store.send "#{attribute}=", value }
        end

        [:reset, :statistics, :dump, :load, :clear].each do |method|
            define_method( method ) { |*args| store.send method, *args }
        end
    end
end
end
