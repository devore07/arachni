require 'spec_helper'

describe Arachni::Reporter::Adapter do
    before :all do
        Arachni::Options.paths.reporters = File.expand_path(
            '../../../components/reporters/', __dir__
        )
    end

    let(:manager) { Arachni::Reporter::Manager.new }
    let(:secret) { 'Reporter-Sentinel-Credential-6bb71ce1' }
    let(:report) do
        issue = Factory[:passive_issue]
        issue.request.headers['Authorization'] = "Bearer #{secret}"
        options = Arachni::Options.to_hash.merge( url: issue.vector.action )
        Arachni::Report.new( options: options ).tap do |candidate|
            candidate.issues = [issue]
        end
    end

    it 'adapts every retained file reporter from one redacted finding' do
        id = report.artifact.findings.first['id']

        %w(json yaml xml html txt).each do |format|
            file = "#{Dir.tmpdir}/arachni-adapter-#{format}-" \
                "#{Arachni::Utilities.generate_token}"
            manager.run format, report, { outfile: file }, true

            output = if format == 'html'
                         Zip::File.open( file ) { |zip| zip.read 'index.html' }
                     else
                         IO.binread file
                     end
            expect(output).to include(id)
            expect(output).not_to include(secret)
        ensure
            FileUtils.rm_f file if file
        end

        expect(manager.available).not_to include('marshal')
    end
end
