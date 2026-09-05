require 'spec_helper'

describe name_from_filename do
    include_examples 'check'

    before do
        allow_any_instance_of(current_check).to receive(:audit_timeout).
            and_wrap_original do |method, payloads, options|
                method.call payloads, options.merge(
                    timeout: 250, timeout_divider: 1, add: 0
                )
            end
    end

    def self.platforms
        [:unix, :windows]
    end

    def self.elements
        [ Element::Form, Element::Link, Element::Cookie, Element::NestedCookie,
          Element::Header, Element::LinkTemplate, Element::JSON, Element::XML ]
    end

    def issue_count_per_element
        {
            Element::Form         => 14,
            Element::Link         => 14,
            Element::Cookie       => 14,
            Element::Header       => 14,
            Element::LinkTemplate => 14,
            Element::JSON         => 14,
            Element::XML          => 28,
            Element::NestedCookie => 8
        }
    end

    easy_test
end
