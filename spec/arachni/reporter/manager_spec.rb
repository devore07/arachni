require 'spec_helper'

describe Arachni::Reporter::Manager do
    before( :each ) do
        Arachni::Options.paths.reporters = fixtures_path + 'reporters/manager_spec/'

        @reporters = described_class.new
    end

    after(:each) do
        @reporters.clear
        File.delete( output ) rescue nil
    end
    let(:output) { File.join( Dir.tmpdir, 'foo' ) }
    let(:report) { Factory[:report] }

    describe '#run' do
        it 'runs a reporter by name' do
            @reporters.run( 'foo', report )

            expect(File.exist?( output )).to be_truthy
        end

        context 'when options are given' do
            it 'passes them to the reporter' do
                options = { 'outfile' => 'stuff' }
                reporter = @reporters.run( :foo, report, options )

                expect(reporter.options).to eq(options.my_symbolize_keys(false))
            end
        end

        context 'when the raise argument is'do
            context 'not given' do
                context 'and the report raises an exception' do
                    it 'does not raise it' do
                        expect { @reporters.run( :error, report ) }.to_not raise_error
                    end
                end
            end

            context 'false' do
                context 'and the report raises an exception' do
                    it 'does not raise it' do
                        expect { @reporters.run( :error, report, {}, false ) }.to_not raise_error
                    end
                end
            end

            context 'true' do
                context 'and the report raises an exception' do
                    it 'does not raise it' do
                        expect { @reporters.run( :error, report, {}, true ) }.to raise_error
                    end
                end
            end
        end
    end

end
