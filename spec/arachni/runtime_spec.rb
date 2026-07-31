require 'spec_helper'

describe Arachni::Runtime do
    def options_with( page_limit )
        Arachni::Options.copy.tap do |options|
            options.scope.page_limit = page_limit
            options.browser_cluster.pool_size = 0
            options.url = 'http://example.com/'
        end
    end

    it 'keeps options, data, state and HTTP clients isolated' do
        first  = described_class.new options_with( 1 )
        second = described_class.new options_with( 2 )

        first.activate do
            Arachni::Data.framework.push_to_url_queue 'http://first.example/'
            Arachni::State.framework.status = :scanning
            Arachni::HTTP::Client.update_cookies 'scan' => 'first'
        end

        second.activate do
            expect(Arachni::Options.scope.page_limit).to eq(2)
            expect(Arachni::Data.framework.url_queue).to be_empty
            expect(Arachni::State.framework.status).not_to eq(:scanning)
            expect(Arachni::HTTP::Client.cookies).to be_empty
        end

        first.activate do
            expect(Arachni::Options.scope.page_limit).to eq(1)
            expect(Arachni::Data.framework.url_queue.pop( true )).
                to eq('http://first.example/')
            expect(Arachni::State.framework.status).to eq(:scanning)
            expect(Arachni::HTTP::Client.cookies.first.value).to eq('first')
        end
    end

    it 'routes a framework queue through its runtime' do
        first  = Arachni::Framework.new options_with( 1 )
        second = Arachni::Framework.new options_with( 2 )

        expect(first.push_to_url_queue( 'http://first.example/', true )).to be_truthy
        expect(second.push_to_url_queue( 'http://second.example/', true )).to be_truthy

        expect(first.runtime.data.framework.url_queue.pop( true )).
            to eq('http://first.example/')
        expect(second.runtime.data.framework.url_queue.pop( true )).
            to eq('http://second.example/')
        expect(first.options.scope.page_limit).to eq(1)
        expect(second.options.scope.page_limit).to eq(2)
    ensure
        [first, second].compact.each do |framework|
            framework.clean_up
            framework.reset
        end
    end
end
