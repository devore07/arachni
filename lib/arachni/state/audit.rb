=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'forwardable'

module Arachni
class State

# Stores and provides access to the state of all audit operations performed by:
#
#   * {Check::Auditor}
#       * {Check::Auditor.audited}
#       * {Check::Auditor#audited}
#       * {Check::Auditor#audited?}
#   * {Element::Capabilities::Auditable}
#
# @author Tasos "Zapotek" Laskos <tasos.laskos@arachni-scanner.com>
class Audit
    extend ::Forwardable

    attr_reader :metadata

    def initialize
        @collection = Support::LookUp::HashSet.new( hasher: :persistent_hash )
        @metadata   = {}
    end

    def statistics
        {
            total: size
        }
    end

    [:<<, :merge, :include?, :empty?, :any?, :size, :hash, :==].each do |method|
        def_delegator :collection, method
    end

    def clear
        collection.clear
        metadata.clear
    end

    def dump( directory )
        FileUtils.mkdir_p( directory )

        Support::SafeData.write( "#{directory}/set", collection.collection.to_a )
    end

    def self.load( directory )
        new.tap do |audit|
            audit.send( :collection ).collection.merge(
                Support::SafeData.read( "#{directory}/set" )
            )
        end
    end

    private

    def collection
        @collection
    end

end

end
end
