require 'spec_helper'

describe Arachni::Processes::Manager do
    subject { described_class.instance }

    before { subject.stop_all }
    after { subject.stop_all }

    def spawn_ready( term_action )
        reader, writer = IO.pipe
        pid = Process.spawn(
            RbConfig.ruby,
            '-e',
            "STDOUT.sync=true; trap('TERM'){ #{term_action} }; puts 'ready'; sleep",
            out: writer
        )
        writer.close
        raise 'Child did not start.' if reader.gets != "ready\n"
        reader.close
        pid
    end

    def alive?( pid )
        Process.kill( 0, pid )
        true
    rescue Errno::ESRCH
        false
    end

    it 'terminates only registered children and force-kills an unresponsive one' do
        sentinel = spawn_ready( 'exit' )
        owned = subject << spawn_ready( "nil" )

        started_at = Process.clock_gettime( Process::CLOCK_MONOTONIC )
        expect(subject.stop_all).to be true

        expect(Process.clock_gettime( Process::CLOCK_MONOTONIC ) - started_at).
            to be < described_class::TERM_TIMEOUT + described_class::KILL_TIMEOUT + 1
        expect(alive?( owned )).to be false
        expect(alive?( sentinel )).to be true
    ensure
        Process.kill( 'KILL', sentinel ) if sentinel && alive?( sentinel )
        Process.wait( sentinel ) if sentinel
    end

    it 'removes a gracefully stopped child from the owned registry' do
        owned = subject << spawn_ready( 'exit' )

        expect(subject.kill( owned )).to be true
        expect(subject.pids).not_to include owned
    end

    it 'does not expose generic process-name cleanup from the global spec hook' do
        helper = File.read( File.expand_path( '../../spec_helper.rb', __dir__ ) )
        expect(helper).not_to include 'killall'
    end
end
