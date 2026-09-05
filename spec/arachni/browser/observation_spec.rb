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

        it 'identifies headless shell for ChromeDriver startup' do
            allow(described_class).to receive(:browser_executable).
                and_return('/opt/chrome-headless-shell')
            allow(described_class).to receive(:command_version).
                and_return('Chrome 120.0.1')

            expect(described_class.compatibility[:browser_name]).
                to eq('chrome-headless-shell')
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
        selenium = double(logs: logs)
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

    it 'preserves browser request and response metadata at the proxy boundary' do
        browser = described_class.allocate
        browser.instance_variable_set :@request_transitions, []
        browser.instance_variable_set :@add_request_transitions, false
        browser.instance_variable_set :@preloads, {}

        request = Arachni::HTTP::Request.new(
            url: 'http://example.com/',
            headers: {
                'If-None-Match'     => '"version"',
                'If-Modified-Since' => 'Wed, 21 Oct 2015 07:28:00 GMT'
            }
        )
        allow(request).to receive(:scope).and_return(double(in?: true))
        allow(browser).to receive(:ignore_request?).and_return(false)
        allow(browser).to receive(:from_preloads).and_return(false)
        allow(browser).to receive(:capture)

        expect(browser.send(
            :request_handler, request,
            Arachni::HTTP::Response.new( url: request.url )
        )).
            to be_truthy
        expect(request.headers['If-None-Match']).to eq('"version"')
        expect(request.headers['If-Modified-Since']).
            to eq('Wed, 21 Oct 2015 07:28:00 GMT')

        response = Arachni::HTTP::Response.new(
            code: 200,
            url:  request.url,
            body: '<body>unchanged</body>',
            headers: {
                'Content-Type'            => 'text/html',
                'Content-Security-Policy' => "default-src 'self'",
                'Cache-Control'           => 'private, max-age=60',
                'Etag'                    => '"version"',
                'Last-Modified'           => 'Wed, 21 Oct 2015 07:28:00 GMT'
            }
        )
        allow(response).to receive(:scope).
            and_return(double(in_domain?: true, out?: false))
        allow(browser).to receive(:request_for_asset?).and_return(false)
        allow(browser).to receive(:enforce_scope?).and_return(false)
        allow(browser).to receive(:whitelist_asset_domains)
        allow(browser).to receive(:save_response)

        browser.send :response_handler, request, response

        expect(response.body).to eq('<body>unchanged</body>')
        expect(response.headers['Content-Security-Policy']).
            to eq("default-src 'self'")
        expect(response.headers['Cache-Control']).
            to eq('private, max-age=60')
        expect(response.headers['Etag']).to eq('"version"')
        expect(response.headers['Last-Modified']).
            to eq('Wed, 21 Oct 2015 07:28:00 GMT')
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

describe Arachni::Browser::Javascript do
    it 'uses public CDP instrumentation without changing the response' do
        selenium = double
        browser  = double(selenium: selenium)
        subject  = described_class.new browser
        response = Arachni::HTTP::Response.new(
            url:     'http://example.com/',
            body:    '<body>unchanged</body>',
            headers: {
                'Content-Security-Policy' => "default-src 'self'",
                'Cache-Control'           => 'private, max-age=60'
            }
        )
        original = response.deep_clone

        expect(selenium).to receive(:execute_cdp).ordered.with(
            'Page.addScriptToEvaluateOnNewDocument',
            hash_including(source: include('window._arachni_js_namespace = true'))
        ).and_return('identifier' => 'script-1')
        expect(selenium).to receive(:execute_cdp).ordered.with(
            'Page.removeScriptToEvaluateOnNewDocument',
            identifier: 'script-1'
        ).and_return({})
        expect(selenium).to receive(:execute_cdp).ordered.with(
            'Page.addScriptToEvaluateOnNewDocument',
            hash_including(source: include('_arachni_js_namespaceDOMMonitor'))
        ).and_return('identifier' => 'script-2')

        expect(subject.instrument( response )).to be_truthy
        expect(subject.instrument( response )).to be_truthy
        expect(response.body).to eq(original.body)
        expect(response.headers).to eq(original.headers)
    end
end
