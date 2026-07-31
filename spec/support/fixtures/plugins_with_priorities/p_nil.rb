=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

class Arachni::Plugins::PNIL < Arachni::Plugin::Base
    def self.info
        {
            name:     'PNIL',
            description: 'Priority fixture.',
            author:   'Tasos "Zapotek" Laskos <tasos.laskos@arachni-scanner.com>',
            version:  '0.1',
        }
    end
end
