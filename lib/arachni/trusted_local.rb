=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require_relative 'error'

module Arachni

# Temporary opt-in boundary for legacy local inputs that can deserialize Ruby
# objects or execute local code.
module TrustedLocal
    ENV_KEY = 'ARACHNI_TRUSTED_LOCAL_UNSAFE'

    class Error < Arachni::Error
    end

    def self.enabled?
        ENV[ENV_KEY] == '1'
    end

    def self.require!( operation )
        return true if enabled?

        fail Error,
             "#{operation} is disabled by default. Review the local input and " \
             "set #{ENV_KEY}=1 inside the contained worker to opt in."
    end
end

end
