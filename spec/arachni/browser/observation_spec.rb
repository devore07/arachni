require 'spec_helper'

describe Arachni::Browser do
    LogEntry = Struct.new( :message, :level, :timestamp )

    describe '.compatibility' do
        before do
            allow(described_class).to receive(:browser_executable).
                and_return('/opt/chrome')
            allow(described_class).to receive(:executable).
                and_return('/opt/chromedriver')
        end

        it 'requires matching browser and driver major versions' do
            allow(described_class).to receive(:command_version).
                with('/opt/chrome').and_return('Google Chrome 120.0.1')
            allow(described_class).to receive(:command_version).
                with('/opt/chromedriver').and_return('ChromeDriver 119.0.1')

            expect { described_class.compatibility }.
                to raise_error(described_class::Error::IncompatibleExecutable)
        end

        it 'builds a supported Selenium service for a compatible pair' do
            allow(described_class).to receive(:command_version).
                and_return('Chrome 120.0.1')
            compatibility = described_class.compatibility

            expect(Selenium::WebDriver::Service).to receive(:chrome).
                with(path: '/opt/chromedriver').and_return(:service)
            expect(described_class.service( compatibility )).to eq(:service)
        end
    end

    it 'captures bounded browser logs with scope, budget, identity and redaction' do
        browser = described_class.allocate
        browser.instance_variable_set :@runtime, Arachni::Runtime.current
        browser.instance_variable_set :@browser_events, []
        browser.instance_variable_set :@last_url, 'http://example.com/'

        performance = [
            performance_log(
                'Network.requestWillBeSent',
                'requestId' => 'request-1',
                'type'      => 'Document',
                'request'   => {
                    'url'    => 'http://example.com/?password=secret',
                    'method' => 'GET'
                }
            ),
            performance_log(
                'Network.responseReceived',
                'requestId' => 'request-1',
                'type'      => 'Document',
                'response'  => {
                    'url'      => 'http://example.com/',
                    'status'   => 200,
                    'mimeType' => 'text/html'
                }
            ),
            performance_log(
                'Page.frameNavigated',
                'frame' => {
                    'id'  => 'frame-1',
                    'url' => 'http://example.com/'
                }
            ),
            performance_log(
                'Network.webSocketCreated',
                'requestId' => 'socket-1',
                'url'       => 'ws://example.com/socket'
            ),
            performance_log(
                'Target.targetCreated',
                'targetInfo' => {
                    'targetId' => 'worker-1',
                    'type'     => 'service_worker',
                    'url'      => 'http://example.com/worker.js'
                }
            )
        ]
        logs = double
        allow(logs).to receive(:get).with(:performance).and_return(performance)
        allow(logs).to receive(:get).with(:browser).and_return([
            LogEntry.new('password=secret', :warning, 1_000)
        ])
        selenium = double(manage: double(logs: logs))
        browser.instance_variable_set :@selenium, selenium

        browser.send :drain_browser_logs

        events = browser.browser_events
        expect(events.map { |event| event[:type] }).to contain_exactly(
            'request', 'response', 'navigation', 'websocket', 'worker', 'console'
        )
        expect(events.to_s).not_to include('secret')
        events.each do |event|
            expect(event[:context][:runtime_id]).to eq(
                Arachni::Runtime.current.random_seed
            )
            expect(event[:context][:scope][:host]).to eq('example.com')
            expect(event[:context][:budget][:limit]).to eq(
                Arachni::Options.policy.browser_event_limit
            )
            expect(event[:context][:redaction]).to eq(applied: true, version: 1)
        end
    end

    it 'observes DOM and storage state through the public WebDriver API' do
        browser = described_class.allocate
        browser.instance_variable_set :@runtime, Arachni::Runtime.current
        browser.instance_variable_set :@browser_events, []
        browser.instance_variable_set :@javascript, double(dom_digest: 'digest')
        browser.instance_variable_set(
            :@selenium,
            double(
                current_url: 'http://example.com/',
                execute_script: {
                    'origin'  => 'http://example.com',
                    'local'   => ['theme'],
                    'session' => []
                }
            )
        )

        browser.send :observe_page_state

        expect(browser.browser_events.map { |event| event[:type] }).
            to eq(%w[dom storage])
    end

    def performance_log( method, params )
        LogEntry.new(
            ::JSON.generate(
                'message' => {
                    'method' => method,
                    'params' => params
                }
            ),
            nil,
            1_000
        )
    end
end
