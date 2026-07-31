require 'spec_helper'

describe Arachni::Report::Artifact do
    let(:report) do
        Factory[:report_empty].tap do |candidate|
            candidate.issues = [Factory[:passive_issue]]
        end
    end
    let(:artifact) { report.artifact }

    it 'validates a deterministic deeply immutable canonical artifact' do
        expect(described_class.validate!( artifact.to_h )).to be_truthy
        expect(::JSON.parse( artifact.pretty_json )).to eq(artifact.to_h)
        expect(artifact.findings.map { |finding| finding['id'] }).
            to eq(artifact.findings.map { |finding| finding['id'] }.sort)
        expect(artifact).to be_frozen
        expect(artifact.to_h).to be_frozen
        expect(artifact.findings).to be_frozen
        expect(artifact.findings.first['evidence']).to be_frozen
    end

    it 'rejects artifacts which do not match the committed schema' do
        invalid = ::JSON.parse artifact.pretty_json
        invalid.delete 'findings'

        expect { described_class.validate! invalid }.
            to raise_error(described_class::SchemaError, /findings is required/)
    end

    it 'preserves the canonical model across AFR persistence' do
        file = "#{Dir.tmpdir}/arachni-artifact-" \
            "#{Arachni::Utilities.generate_token}.afr"
        IO.binwrite file, report.to_afr

        expect(Arachni::Report.load( file ).artifact.to_h).to eq(artifact.to_h)
    ensure
        File.delete file if file && File.exist?( file )
    end
end
