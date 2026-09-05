require 'spec_helper'

describe name_from_filename do
    include_examples 'check'

    def self.elements
        [ Element::Form, Element::Link, Element::Cookie, Element::NestedCookie,
          Element::Header, Element::LinkTemplate, Element::JSON, Element::XML ]
    end

    def issue_count_per_element
        # Counts represent distinct findings after Rack 3 request transport
        # normalization; every configured mutation is still audited.
        {
            Element::Form         => 175,
            Element::Link         => 175,
            Element::Cookie       => 75,
            Element::Header       => 75,
            Element::LinkTemplate => 150,
            Element::JSON         => 75,
            Element::XML          => 150,
            Element::NestedCookie => 225
        }
    end

    easy_test
end
