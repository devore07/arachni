require 'spec_helper'

describe Arachni::Policy do
    def policy_for( answers, **options )
        described_class.new(
            Arachni::Options.instance,
            **{ resolver: ->( host ) { answers.fetch host } }.merge( options )
        )
    end

    before do
        Arachni::Options.url = 'http://example.com:8080/'
    end

    it 'requires an explicit policy for private targets' do
        Arachni::Options.url = 'http://internal.example:8080/'
        policy = policy_for({ 'internal.example' => ['10.0.0.4'] })

        expect { policy.authorize!( Arachni::Options.url ) }.
            to raise_error(Arachni::Policy::Denied) { |error|
                expect(error.decision.reason).to eq(:private_address_not_allowed)
            }

        Arachni::Options.policy.allowed_private_ranges = ['10.0.0.0/24']
        decision = policy_for({ 'internal.example' => ['10.0.0.4'] }).
            authorize!( Arachni::Options.url )
        expect(decision.reason).to eq(:target_admitted)
    end

    it 'never admits metadata or link-local addresses through the private allowlist' do
        Arachni::Options.policy.allowed_private_ranges = ['0.0.0.0/0', '::/0']

        {
            'metadata.example' => ['169.254.169.254'],
            'carrier.example'  => ['100.100.100.200'],
            'link.example'     => ['fe80::1']
        }.each do |host, answers|
            Arachni::Options.url = "http://#{host}:8080/"
            expect { policy_for({ host => answers }).authorize!( Arachni::Options.url ) }.
                to raise_error(Arachni::Policy::Denied)
        end
    end

    it 'denies host, port and redirect escapes with non-secret reasons' do
        policy = policy_for(
            {
                'example.com' => ['93.184.216.34'],
                'other.test'  => ['93.184.216.35']
            }
        )

        {
            'http://other.test:8080/' => :host_out_of_scope,
            'http://example.com:8081/' => :port_out_of_scope
        }.each do |url, reason|
            expect { policy.authorize!( url ) }.
                to raise_error(Arachni::Policy::Denied) { |error|
                    expect(error.decision.reason).to eq(reason)
                }
        end

        expect {
            policy.authorize!(
                'http://other.test:8080/',
                source:        :redirect,
                redirect_from: 'http://example.com:8080/start'
            )
        }.to raise_error(Arachni::Policy::Denied) { |error|
            expect(error.decision.reason).to eq(:redirect_host_escape)
        }

        expect {
            policy.authorize!(
                'https://example.com:8080/',
                source:        :redirect,
                redirect_from: 'http://example.com:8080/start'
            )
        }.to raise_error(Arachni::Policy::Denied) { |error|
            expect(error.decision.reason).to eq(:redirect_scheme_escape)
        }
    end

    it 'sorts DNS answers and fails closed on rebinding' do
        calls = 0
        policy = described_class.new(
            Arachni::Options.instance,
            resolver: lambda do |_host|
                calls += 1
                calls == 1 ?
                    %w[93.184.216.35 93.184.216.34] :
                    %w[93.184.216.34 93.184.216.36]
            end
        )

        expect(policy.authorize!( Arachni::Options.url ).addresses).
            to eq(%w[93.184.216.34 93.184.216.35])
        expect { policy.authorize!( Arachni::Options.url ) }.
            to raise_error(Arachni::Policy::Denied) { |error|
                expect(error.decision.reason).to eq(:dns_rebinding)
            }
    end

    it 'sends no mutations in passive mode' do
        Arachni::Options.policy.mode = :passive
        policy = policy_for({ 'example.com' => ['93.184.216.34'] })

        expect {
            policy.authorize_request!(
                Arachni::Options.url, method: :get, mutation: true
            )
        }.to raise_error(Arachni::Policy::Skipped) { |error|
            expect(error.decision.reason).to eq(:passive_mutation)
        }
        expect(policy.counters).to eq({})
    end

    it 'stops passive mutations before a transport receives them' do
        target = TCPServer.new '0.0.0.0', 0
        url = "http://0.0.0.0:#{target.addr[1]}/"
        Arachni::Options.url = url
        Arachni::Options.policy.mode = :passive
        Arachni::Options.policy.allowed_private_ranges = ['0.0.0.0/32']

        expect {
            Arachni::HTTP::Request.new(
                url: url, policy_mutation: true
            ).run
        }.to raise_error(Arachni::Policy::Skipped)
        expect(IO.select( [target], nil, nil, 0.2 )).to be_nil
    ensure
        target.close if target && !target.closed?
    end

    it 'blocks destructive methods and sensitive paths in safe-active mode' do
        Arachni::Options.policy.sensitive_paths = ['/admin/']
        policy = policy_for({ 'example.com' => ['93.184.216.34'] })

        {
            [:delete, '/']        => :destructive_method,
            [:get, '/admin/jobs'] => :sensitive_path
        }.each do |(method, path), reason|
            expect {
                policy.authorize_request!(
                    "http://example.com:8080#{path}", method: method
                )
            }.to raise_error(Arachni::Policy::Skipped) { |error|
                expect(error.decision.reason).to eq(reason)
            }
        end
    end

    it 'requires invasive mode and still enforces per-scan budgets' do
        Arachni::Options.policy.mode = :invasive
        Arachni::Options.policy.request_limit = 1
        policy = policy_for({ 'example.com' => ['93.184.216.34'] })

        policy.authorize_request!(
            Arachni::Options.url, method: :delete, mutation: true
        )
        expect(policy.manifest[:mode]).to eq(:invasive)
        expect(policy.manifest[:methods]).to eq(['any'])
        expect(policy.counters).to eq(requests: 1, mutations: 1)

        expect {
            policy.authorize_request!( Arachni::Options.url, method: :get )
        }.to raise_error(Arachni::Policy::BudgetExceeded) { |error|
            expect(error.decision.reason).to eq(:request_budget)
        }
    end

    it 'stops requests after the total duration budget' do
        now = 10.0
        Arachni::Options.policy.duration_limit = 5
        policy = policy_for(
            { 'example.com' => ['93.184.216.34'] },
            clock: -> { now }
        )
        now = 15.0

        expect {
            policy.authorize_request!( Arachni::Options.url, method: :get )
        }.to raise_error(Arachni::Policy::BudgetExceeded) { |error|
            expect(error.decision.reason).to eq(:duration_budget)
        }
    end

    it 'budgets browser events and exposes categorized policy evidence' do
        Arachni::Options.policy.mode = :invasive
        Arachni::Options.policy.browser_event_limit = 1
        policy = policy_for({ 'example.com' => ['93.184.216.34'] })

        policy.authorize_browser_event!( Arachni::Options.url )
        expect {
            policy.authorize_browser_event!( Arachni::Options.url )
        }.to raise_error(Arachni::Policy::BudgetExceeded)

        expect(policy.report[:counters][:browser_events]).to eq(1)
        expect(policy.report[:decisions].last[:status]).
            to eq(:budget_exhausted)
    end

    it 'rejects imported surfaces before queueing and reports the decision' do
        framework = Arachni::Framework.new
        framework.options.url = 'http://example.com:8080/'

        expect(
            framework.push_imported_url( 'http://other.example:8080/' )
        ).to be false
        expect(framework.url_queue_total_size).to eq(0)

        evidence = framework.report.policy[:decisions].last
        expect(evidence[:source]).to eq('import')
        expect(evidence[:status]).to eq(:denied)
    ensure
        framework.clean_up if framework
    end

    it 'rejects browser navigation before WebDriver is touched' do
        browser = Arachni::Browser.allocate
        browser.instance_variable_set :@runtime, Arachni::Runtime.current

        expect(browser.goto( 'http://169.254.169.254/' )).to be_nil
        decision = Arachni::Runtime.current.policy.decisions.last
        expect(decision.source).to eq('browser_navigation')
        expect(decision.reason).to eq(:host_out_of_scope)
    end

    it 'aborts and reports a response-byte budget before retaining the body' do
        target = TCPServer.new '0.0.0.0', 0
        url = "http://0.0.0.0:#{target.addr[1]}/"
        Arachni::Options.url = url
        Arachni::Options.policy.allowed_private_ranges = ['0.0.0.0/32']
        Arachni::Options.policy.response_bytes_limit = 5

        server = Thread.new do
            connection = target.accept
            while (line = connection.gets)
                break if line == "\r\n"
            end
            connection.write(
                "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n" \
                "Connection: close\r\n\r\nA\r\n0123456789\r\n0\r\n\r\n"
            )
            connection.close
        rescue Errno::EPIPE
        end

        response = Arachni::HTTP::Request.new(
            url: url, response_max_size: -1
        ).run
        server.join

        expect(response.body).to eq('')
        expect(Arachni::Runtime.current.policy.decisions.last.reason).
            to eq(:response_bytes_budget)
    ensure
        server.kill if server&.alive?
        target.close if target && !target.closed?
    end

    it 'aborts a redirect escape before the denied target receives a request' do
        source = TCPServer.new '0.0.0.0', 0
        denied = TCPServer.new '0.0.0.0', 0
        source_url = "http://0.0.0.0:#{source.addr[1]}/"
        denied_url = "http://0.0.0.0:#{denied.addr[1]}/"
        Arachni::Options.url = source_url
        Arachni::Options.policy.allowed_private_ranges = ['0.0.0.0/32']

        source_thread = Thread.new do
            connection = source.accept
            while (line = connection.gets)
                break if line == "\r\n"
            end
            connection.write(
                "HTTP/1.1 302 Found\r\nLocation: #{denied_url}" \
                "\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            )
            connection.close
        end

        response = Arachni::HTTP::Request.new(
            url: source_url, follow_location: true
        ).run
        source_thread.join

        expect(response).to_not be_nil
        expect(IO.select( [denied], nil, nil, 0.2 )).to be_nil
        expect(Arachni::Runtime.current.policy.decisions.last.reason).
            to eq(:redirect_port_escape)
    ensure
        source_thread.kill if source_thread&.alive?
        source.close if source && !source.closed?
        denied.close if denied && !denied.closed?
    end
end
