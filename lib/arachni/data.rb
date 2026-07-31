=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

module Arachni

# Stores and provides access to the data of the system.
#
# @author Tasos "Zapotek" Laskos <tasos.laskos@arachni-scanner.com>
class Data

    # {Data} error namespace.
    #
    # All {Data} errors inherit from and live under it.
    #
    # @author Tasos "Zapotek" Laskos <tasos.laskos@arachni-scanner.com>
    class Error < Arachni::Error
    end

    require_relative 'data/framework'
    require_relative 'data/session'
    require_relative 'data/issues'
    require_relative 'data/plugins'

    # Per-runtime data storage.
    class Store
        ATTRIBUTES = [:framework, :session, :issues, :plugins].freeze

        attr_accessor *ATTRIBUTES

        def initialize
            reset
        end

        def reset
            @framework = Framework.new
            @session   = Session.new
            @issues    = Issues.new
            @plugins   = Plugins.new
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
                return Arachni::Runtime.current.data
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
