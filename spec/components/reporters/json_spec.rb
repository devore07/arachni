require 'spec_helper'

describe name_from_filename do
    include_examples 'reporter'

    test_with_full_report do
        json = IO.read( outfile ).force_encoding( 'UTF-8' )
        expect(full_report.artifact.pretty_json).to eq(json)
        expect(JSON.parse( json )['schema_version']).to eq(1)
    end

    test_with_empty_report do
        json = IO.read( outfile )
        expect(empty_report.artifact.pretty_json).to eq(json)
        expect(JSON.parse( json )['findings']).to eq([])
    end
end
