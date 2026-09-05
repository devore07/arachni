require 'spec_helper'

describe name_from_filename do
    include_examples 'check'

    def self.elements
        [ Element::Form, Element::Link, Element::Cookie, Element::NestedCookie,
          Element::Header, Element::LinkTemplate ]
    end

    def issue_count_per_element
        # Counts represent distinct findings accepted by Rack 3 and Puma;
        # every configured script-context mutation is still audited.
        {
            Element::Form         => 54,
            Element::Link         => 54,
            Element::Cookie       => 32,
            Element::Header       => 24,
            Element::LinkTemplate => 18,
            Element::NestedCookie => 32
        }
    end

    easy_test
end
