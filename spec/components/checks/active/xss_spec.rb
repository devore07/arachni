require 'spec_helper'

describe name_from_filename do
    include_examples 'check'

    def self.elements
        [ Element::Form, Element::Link, Element::Cookie, Element::NestedCookie,
          Element::Header, Element::LinkTemplate ]
    end

    def issue_count_per_element
        # Counts represent distinct findings after Rack 3 request transport
        # normalization; every configured mutation is still audited.
        {
            Element::Form         => 19,
            Element::Link         => 21,
            Element::Cookie       => 7,
            Element::Header       => 6,
            Element::LinkTemplate => 12,
            Element::NestedCookie => 7
        }
    end

    easy_test
end
