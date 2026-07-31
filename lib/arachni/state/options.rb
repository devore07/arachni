=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

module Arachni
class State

# @author Tasos "Zapotek" Laskos <tasos.laskos@arachni-scanner.com>
class Options

    def statistics
        {
            url:     Arachni::Options.url,
            checks:  Arachni::Options.checks,
            plugins: Arachni::Options.plugins.keys
        }
    end

    def dump( directory )
        FileUtils.mkdir_p( directory )
        Support::SafeData.write(
            "#{directory}/options",
            Arachni::Options.to_rpc_data
        )
    end

    def self.load( directory )
        Arachni::Options.update(
            Support::SafeData.read( "#{directory}/options" )
        )
        new
    end

    def clear
    end

end

end
end
