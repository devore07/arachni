require 'spec_helper'

describe name_from_filename do
    include_examples 'reporter'

    test_with_full_report do
        expect(IO.read( outfile )).
            to include(full_report.artifact.findings.first['id'])
    end
    test_with_empty_report
end
