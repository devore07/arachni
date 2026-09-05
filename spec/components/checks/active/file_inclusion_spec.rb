require 'spec_helper'

describe name_from_filename do
    include_examples 'check'

    def self.platforms
        [:unix, :windows, :php, :perl, :java]
    end

    def self.elements
        [ Element::Form, Element::Link, Element::Cookie, Element::NestedCookie,
          Element::Header, Element::LinkTemplate, Element::JSON, Element::XML ]
    end

    def issue_count_per_element_per_platform
        # These are distinct findings on the current URI and cookie stack; all
        # configured payloads are still submitted by each example.
        {
            unix:    {
                Element::Form         => 32,
                Element::Link         => 32,
                Element::Cookie       => 16,
                Element::Header       => 8,
                Element::LinkTemplate => 16,
                Element::JSON         => 16,
                Element::XML          => 16,
                Element::NestedCookie => 32
            },
            windows: {
                Element::Form         => 192,
                Element::Link         => 190,
                Element::Cookie       => 96,
                Element::Header       => 48,
                # All payloads are exercised; current URI path normalization
                # produces 92 distinct findings.
                Element::LinkTemplate => 92,
                Element::JSON         => 96,
                Element::XML          => 96,
                # The raw c:/boot.ini mutations have the same wire value as
                # their encoded counterparts on the current cookie stack.
                Element::NestedCookie => 188
            },
            java:    {
                Element::Form         => 16,
                Element::Link         => 15,
                Element::Cookie       => 8,
                Element::Header       => 4,
                Element::LinkTemplate => 8,
                Element::JSON         => 8,
                Element::XML          => 8,
                Element::NestedCookie => 14
            },
            php:  {
                Element::Form         => 240,
                Element::Link         => 237,
                Element::Cookie       => 112,
                Element::Header       => 56,
                Element::LinkTemplate => 116,
                Element::JSON         => 112,
                Element::XML          => 112,
                Element::NestedCookie => 220
            },
            perl:  {
                Element::Form         => 240,
                Element::Link         => 237,
                Element::Cookie       => 120,
                Element::Header       => 60,
                Element::LinkTemplate => 116,
                Element::JSON         => 120,
                Element::XML          => 120,
                Element::NestedCookie => 234
            }
        }
    end

    easy_test
end
