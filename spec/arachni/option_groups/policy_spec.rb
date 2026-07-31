require 'spec_helper'

describe Arachni::OptionGroups::Policy do
    include_examples 'option_group'
    subject { described_class.new }

    it 'defaults to no private ranges or additional ports' do
        expect(subject.allowed_private_ranges).to eq([])
        expect(subject.allowed_ports).to eq([])
    end

    it 'reports invalid ranges and ports' do
        subject.allowed_private_ranges = ['invalid']
        subject.allowed_ports = [0, 65_536]

        expect(subject.validate).to eq(
            allowed_private_ranges: ['invalid'],
            allowed_ports:          [0, 65_536]
        )
    end
end
