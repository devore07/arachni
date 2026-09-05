require 'spec_helper'

describe name_from_filename do
    include_examples 'check'

    def self.elements
        [ Element::Form, Element::Link, Element::Cookie, Element::NestedCookie,
          Element::Header, Element::JSON, Element::XML ]
    end

    def issue_count_per_element
        # Counts represent distinct findings after Rack 3 request transport
        # normalization; every configured mutation is still audited.
        {
            Element::Form         => 18,
            Element::Link         => 18,
            Element::Cookie       => 9,
            Element::Header       => 9,
            Element::JSON         => 9,
            Element::XML          => 18,
            Element::NestedCookie => 12
        }
    end

    easy_test
end
