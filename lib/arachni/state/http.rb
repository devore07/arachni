=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

module Arachni
class State

# @author Tasos "Zapotek" Laskos <tasos.laskos@arachni-scanner.com>
class HTTP

    # @return   [Hash]
    #   HTTP headers for the {Arachni::HTTP::Client#headers}.
    attr_reader :headers

    # @return   [CookieJar]
    #   Cookie-jar for {Arachni::HTTP::Client#cookie_jar}.
    attr_reader :cookie_jar

    def initialize
        @headers    = Arachni::HTTP::Headers.new
        @cookie_jar = Arachni::HTTP::CookieJar.new
    end

    def statistics
        {
            cookies: @cookie_jar.cookies.map(&:to_s).uniq
        }
    end

    def dump( directory )
        FileUtils.mkdir_p( directory )

        Support::SafeData.write( "#{directory}/headers", headers.to_h )
        Support::SafeData.write(
            "#{directory}/cookie_jar",
            cookie_jar.cookies( true ).map(&:to_rpc_data)
        )
    end

    def self.load( directory )
        http = new

        http.headers.merge! Support::SafeData.read( "#{directory}/headers" )
        cookies = Support::SafeData.read( "#{directory}/cookie_jar" ).
            map { |cookie| Element::Cookie.from_rpc_data( cookie ) }
        http.cookie_jar.update cookies

        http
    end

    def clear
        @cookie_jar.clear
        @headers.clear
    end

end
end
end
