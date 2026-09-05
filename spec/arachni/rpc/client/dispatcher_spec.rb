require 'spec_helper'

describe Arachni::RPC::Client::Dispatcher do
    before( :all ) do
        Arachni::Options.paths.services = "#{fixtures_path}services/"

        @dispatcher = dispatcher_light_spawn
    end

    it 'maps the remote handlers to local objects' do
        args = [ 'stuff', 'here', { 'blah' => true } ]
        expect(@dispatcher.echo.echo( *args )).to eq(args)
    end

    describe '#node' do
        it 'provides access to the node data' do
            expect(@dispatcher.node.info.is_a?( Hash )).to be_truthy
        end
    end

end
