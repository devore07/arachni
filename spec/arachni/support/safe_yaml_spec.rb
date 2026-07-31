require 'spec_helper'

describe Arachni::Support::SafeYAML do
    it 'loads bounded primitive mappings, sequences, and scalars' do
        yaml = <<~YAML
            ---
            string: value
            quoted: "true"
            bool: true
            integer: 12
            float: 1.5
            nothing:
            symbol: :links
            array: [one, 2, false]
            binary: !!binary AA==
        YAML

        expect(described_class.load( yaml )).to eq(
            'string'  => 'value',
            'quoted'  => 'true',
            'bool'    => true,
            'integer' => 12,
            'float'   => 1.5,
            'nothing' => nil,
            'symbol'  => :links,
            'array'   => ['one', 2, false],
            'binary'  => "\0".b
        )
    end

    it 'loads multiple primitive documents without merging them' do
        expect(described_class.load_stream( "---\na: 1\n---\nb: 2\n" )).
            to eq([{ 'a' => 1 }, { 'b' => 2 }])
    end

    it 'loads every bundled SQL signature as bounded strings and regexes' do
        files = Dir[
            File.expand_path(
                '../../../components/checks/active/sql_injection/regexps/*.yaml',
                __dir__
            )
        ]
        expect(files).not_to be_empty

        files.each do |file|
            signatures = described_class.load_file file
            expect(signatures).to be_a Hash
            signatures.each do |substring, pattern|
                expect(substring).to be_a String
                expect(Arachni::Support::SafeRegexp.compile( pattern )).
                    to be_a Regexp
            end
        end
    end

    it 'rejects Ruby object tags with a migration error' do
        expect {
            described_class.load "--- !ruby/object:Object {}\n"
        }.to raise_error described_class::Error, /Unsupported YAML tag.*migrate/
    end

    it 'rejects aliases before expansion' do
        yaml = "---\nbase: &base [one]\ncopy: *base\n"
        expect {
            described_class.load yaml
        }.to raise_error described_class::Error, /anchors|aliases/
    end

    it 'rejects duplicate mapping keys' do
        expect {
            described_class.load "---\nkey: one\nkey: two\n"
        }.to raise_error described_class::Error, /Duplicate/
    end

    it 'rejects oversized input before parsing' do
        expect {
            described_class.load 'a' * (described_class::MAX_BYTES + 1)
        }.to raise_error described_class::Error, /input limit/
    end
end

describe Arachni::Support::SafeRegexp do
    it 'compiles a bounded expression' do
        expect(described_class.compile( 'value', Regexp::IGNORECASE )).
            to eq(/value/i)
    end

    it 'rejects invalid expressions' do
        expect {
            described_class.compile '['
        }.to raise_error described_class::Error, /Invalid/
    end

    it 'rejects oversized expressions' do
        expect {
            described_class.compile 'a' * (described_class::MAX_SOURCE_BYTES + 1)
        }.to raise_error described_class::Error, /limit/
    end
end
