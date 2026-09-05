require 'spec_helper'

describe WebServerManager do
    subject(:manager) { described_class.send( :new ) }

    it 'allocates fixture ports only when their server starts' do
        expect(manager.port_for( :browser )).to be_nil
        expect(manager.up?( :browser )).to be(false)

        allow(Arachni::Utilities).to receive(:available_port).and_return( 39_123 )
        allow(Process).to receive(:spawn).and_return( 123_456 )
        allow(Arachni::Processes::Manager.global_instance).
            to receive(:<<).with( 123_456 ).and_return( 123_456 )
        allow(manager).to receive(:up?).and_return(true)

        expect(manager.spawn( :browser )).to eq('http://127.0.0.1:39123')
    end
end
