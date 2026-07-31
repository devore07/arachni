=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

module Arachni
class State

# Stores and provides access to the state of the {Arachni::ElementFilter}.
#
# @author Tasos "Zapotek" Laskos <tasos.laskos@arachni-scanner.com>
class ElementFilter

    TYPES = [:forms, :links, :link_templates, :cookies, :jsons, :xmls]

    TYPES.each do |type|
        attr_reader type
    end

    def initialize
        TYPES.each do |type|
            instance_variable_set "@#{type}",
                                  Support::LookUp::HashSet.new( hasher: :persistent_hash )
        end
    end

    def statistics
        TYPES.inject({}) { |h, type| h.merge!( type => send(type).size) }
    end

    def dump( directory )
        FileUtils.mkdir_p( directory )

        Support::SafeData.write(
            "#{directory}/sets",
            TYPES.each_with_object({}) do |type, sets|
                sets[type] = send(type).collection.to_a
            end
        )
    end

    def self.load( directory )
        sets = Support::SafeData.read( "#{directory}/sets" )
        new.tap do |filter|
            TYPES.each do |type|
                filter.send(type).collection.merge sets.fetch( type )
            end
        end
    end

    def ==( other )
        hash == other.hash
    end

    def hash
        TYPES.map { |type| send(type).hash }.hash
    end

    def clear
        TYPES.each { |type| send(type).clear }
    end

end

end
end
