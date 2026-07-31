require 'spec_helper'

describe Arachni::Runtime do
    def options_with( page_limit, url = 'http://example.com/' )
        Arachni::Options.copy.tap do |options|
            options.scope.page_limit = page_limit
            options.browser_cluster.pool_size = 0
            options.url = url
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
        first  = Arachni::Framework.new options_with( 1, 'http://first.example/' )
        second = Arachni::Framework.new options_with( 2, 'http://second.example/' )
        [first, second].each do |framework|
            framework.runtime.policy.resolver = ->( _ ) { ['93.184.216.34'] }
        end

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
        end
    end

    it 'owns platform fingerprints and snapshot state' do
        first  = described_class.new options_with( 1 )
        second = described_class.new options_with( 2 )
        first_fingerprinter = nil

        first.activate do
            Arachni::Platform::Manager['http://first.example/'] << :unix
            first_fingerprinter = Arachni::Platform::Manager.fingerprinters['test']
            Arachni::Snapshot.location = '/tmp/first.afs'
        end
        second.activate do
            expect(Arachni::Platform::Manager).to be_empty
            expect(Arachni::Platform::Manager.fingerprinters['test']).
                to equal(first_fingerprinter)
            expect(Arachni::Snapshot).not_to be_restored
        end
    end

    it 'owns browser asset domains and the scan seed' do
        first  = described_class.new options_with( 1 )
        second = described_class.new options_with( 2 )

        first.activate do
            Arachni::Browser.add_asset_domain 'http://first.example/asset.js'
        end
        second.activate do
            expect(Arachni::Browser.asset_domains).to be_empty
            expect(Arachni::Utilities.random_seed).not_to eq(first.random_seed)
        end
    end

    it 'activates itself while cleaning owned resources' do
        runtime = described_class.new options_with( 1 )
        queue_path = runtime.activate do
            queue = runtime.data.framework.page_queue
            queue.max_buffer_size = 0
            queue << 'owned'
            queue.disk.first
        end
        expect(runtime.http).to receive(:abort) do
            expect(described_class.current).to equal(runtime)
        end

        runtime.clean_up
        expect(File.exist?( queue_path )).to be_falsey
    end

    it 'does not expose process-global scanner reset choreography' do
        resetters = [
            Arachni::Framework,
            Arachni::Platform::Manager,
            Arachni::Check::Manager,
            Arachni::Plugin::Manager,
            Arachni::Reporter::Manager,
            Arachni::Check::Auditor,
            Arachni::ElementFilter,
            Arachni::Element::Capabilities::Auditable,
            Arachni::Element::Capabilities::Analyzable,
            Arachni::Element::Capabilities::Analyzable::Timeout,
            Arachni::Snapshot
        ]

        expect(resetters.select { |owner| owner.respond_to? :reset }).to be_empty
        expect(Arachni::Framework.instance_methods).not_to include(:reset, :restart)
        expect(Arachni::Utilities).not_to respond_to(:remove_constants)
    end
end
