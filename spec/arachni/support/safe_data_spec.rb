require 'spec_helper'

describe Arachni::Support::SafeData do
    let(:path) do
        @path = "#{Dir.tmpdir}/safe-data-#{Arachni::Utilities.generate_token}"
    end

    after do
        FileUtils.rm_f @path if @path
    end

    it 'round-trips only supported native types' do
        data = {
            nil => true,
            key: [
                false,
                12,
                1.25,
                Float::INFINITY,
                "binary-\xff".b,
                /stuff/im,
                Time.utc( 2026, 7, 31 ),
                Set.new([:entry])
            ]
        }

        expect(described_class.load( described_class.dump( data ) )).to eq(data)
    end

    it 'rejects unsupported types' do
        expect {
            described_class.dump Object.new
        }.to raise_error described_class::Error, /Unsupported safe data type/
    end

    it 'rejects unknown versions and types' do
        document = JSON.parse( described_class.dump( 'value' ) )
        document['version'] += 1
        expect {
            described_class.load JSON.generate( document )
        }.to raise_error described_class::Error, /Unsupported safe data version/

        document['version'] = described_class::VERSION
        document['data'] = { '$type' => 'object', 'data' => 'value' }
        expect {
            described_class.load JSON.generate( document )
        }.to raise_error described_class::Error, /Unknown safe data type/
    end

    it 'rejects truncation and oversized input' do
        dump = described_class.dump( 'value' )
        expect {
            described_class.load dump[0...-1]
        }.to raise_error described_class::Error, /Malformed safe data/

        expect {
            described_class.load 'x' * (described_class::MAX_BYTES + 1)
        }.to raise_error described_class::Error, /size limit/
    end

    it 'does not replace a valid file after a partial write' do
        described_class.write path, 'valid'
        previous = IO.binread path
        allow(described_class).to receive(:dump).and_raise 'interrupted'

        expect {
            described_class.write path, 'replacement'
        }.to raise_error RuntimeError, /interrupted/
        expect(IO.binread( path )).to eq(previous)
    end
end
