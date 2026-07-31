=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

module Arachni

# Owns the mutable resources for one scan.
class Runtime
    THREAD_KEY = :arachni_runtime

    attr_reader :options
    attr_reader :data
    attr_reader :state
    attr_reader :http

    def self.current
        Thread.current[THREAD_KEY]
    end

    def initialize( options )
        @options = options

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

    def wrap( callable = nil, &block )
        callable ||= block
        proc { |*args| activate { callable.call *args } }
    end
end
end
