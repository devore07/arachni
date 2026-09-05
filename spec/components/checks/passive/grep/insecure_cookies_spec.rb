require 'spec_helper'

describe name_from_filename do
    include_examples 'check'

    before do
        allow( Selenium::WebDriver::Chrome::Options ).to receive( :new ).
            and_wrap_original do |constructor, **options|
                constructor.call( **options ).tap do |chrome_options|
                    chrome_options.accept_insecure_certs = true
                end
            end
    end

    def self.elements
        [ Element::Cookie ]
    end

    def issue_count
        3
    end

    easy_test { expect(issues.map { |i| i.vector.name }.sort).to eq %w(cookie cookie2 jscookie).sort }
end
