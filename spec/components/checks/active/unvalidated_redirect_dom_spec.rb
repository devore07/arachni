require 'spec_helper'

describe name_from_filename do
    include_examples 'check'

    def self.elements
        [ Element::Form::DOM, Element::Link::DOM, Element::Cookie::DOM,
          Element::UIForm::DOM ]
    end

    def issue_count_per_element
        {
            Element::Form::DOM   => 3,
            Element::Link::DOM   => 3,
            Element::Cookie::DOM => 3,
            Element::UIForm::DOM => 3
        }
    end

    alias_method :run_test_with_default_payloads, :run_test

    def run_test( element, platform, run_checks, &block )
        payload_root = target_url element, platform
        # Keep redirect targets local and distinguishable without query data,
        # which the retained link-page adapter does not preserve.
        allow(current_check).to receive(:payloads).and_return(
            3.times.map { |i| "#{payload_root}/redirect/#{i}" }
        )
        current_check.instance_variable_set :@set_payloads, nil
        run_test_with_default_payloads element, platform, run_checks, &block
    end

    easy_test
end
