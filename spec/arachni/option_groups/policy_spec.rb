require 'spec_helper'

describe Arachni::OptionGroups::Policy do
    include_examples 'option_group'
    subject { described_class.new }

    it 'defaults to safe-active behavior and bounded resources' do
        expect(subject.mode).to eq(:safe_active)
        expect(subject.allowed_private_ranges).to eq([])
        expect(subject.allowed_ports).to eq([])
        expect(subject.sensitive_paths).to eq([])
        described_class::BUDGETS.each do |name, value|
            expect(subject.send(name)).to eq(value)
        end
    end

    it 'reports invalid modes, ranges, paths, ports, and budgets' do
        subject.mode = :unknown
        subject.allowed_private_ranges = ['invalid']
        subject.allowed_ports = [0, 65_536]
        subject.sensitive_paths = ['admin']
        subject.request_limit = 0

        expect(subject.validate).to eq(
            mode:                   :unknown,
            allowed_private_ranges: ['invalid'],
            allowed_ports:          [0, 65_536],
            sensitive_paths:        ['admin'],
            request_limit:          0
        )
    end
end
