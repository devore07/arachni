require 'spec_helper'

describe name_from_filename do
    include_examples 'check'

    def self.elements
        [ Element::Form, Element::Link, Element::Cookie, Element::NestedCookie,
          Element::Header ]
    end

    def issue_count_per_element
        # Counts represent distinct findings accepted by Rack 3 and Puma;
        # every configured event mutation is still audited.
        {
            Element::Form         => 114,
            Element::Link         => 114,
            Element::Cookie       => 114,
            Element::Header       => 114,
            Element::LinkTemplate => 114,
            Element::NestedCookie => 228
        }
    end

    easy_test
end
