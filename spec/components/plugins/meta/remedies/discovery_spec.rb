require 'spec_helper'

describe name_from_filename do
    include_examples 'plugin'

    before( :all ) do
        options.url = url
        options.audit.element :forms
    end

    before { framework.checks.load :common_files }

    context 'when issues have similar response bodies' do
        it 'marks them as untrusted and adds remarks' do
            run

            expect(framework.report.issues).not_to be_empty
            framework.report.issues.each do |issue|
                expect(issue).to be_untrusted
                expect(issue.remarks).to include :meta_analysis
            end
        end
    end

end
