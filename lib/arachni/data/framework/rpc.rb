=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

module Arachni
class Data
class Framework

# Data for {Arachni::RPC::Server::Framework}.
#
# @author Tasos "Zapotek" Laskos <tasos.laskos@arachni-scanner.com>
class RPC

    # @return   [Support::Database::Queue]
    attr_reader :distributed_page_queue

    def initialize
        @distributed_page_queue = Support::Database::Queue.new
    end

    def statistics
        { distributed_page_queue: @distributed_page_queue.size }
    end

    def dump( directory )
        FileUtils.mkdir_p( directory )

        page_queue_directory = "#{directory}/distributed_page_queue/"

        FileUtils.rm_rf( page_queue_directory )
        FileUtils.mkdir_p( page_queue_directory )

        pages = distributed_page_queue.buffer +
            distributed_page_queue.disk.map do |path|
                distributed_page_queue.unserialize( IO.binread( path ) )
            end
        pages.each_with_index do |page, i|
            Support::SafeData.write(
                "#{page_queue_directory}/#{format( '%08d', i )}",
                Arachni::RPC::Serializer.rpc_data( page )
            )
        end
    end

    def self.load( directory )
        rpc = new

        Dir["#{directory}/distributed_page_queue/*"].sort.each do |page_file|
            rpc.distributed_page_queue << Page.from_rpc_data(
                Support::SafeData.read( page_file )
            )
        end

        rpc
    end

    def clear
        @distributed_page_queue.clear
    end

end

end
end
end
