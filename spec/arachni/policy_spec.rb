require 'spec_helper'

describe Arachni::Policy do
    def policy_for( answers )
        described_class.new(
            Arachni::Options.instance,
            resolver: ->( host ) { answers.fetch host }
        )
    end

    before do
        Arachni::Options.url = 'http://example.com:8080/'
    end

    it 'requires an explicit policy for private targets' do
        Arachni::Options.url = 'http://internal.example:8080/'
        policy = policy_for 'internal.example' => ['10.0.0.4']

        expect { policy.authorize!( Arachni::Options.url ) }.
            to raise_error(Arachni::Policy::Denied) { |error|
                expect(error.decision.reason).to eq(:private_address_not_allowed)
            }

        Arachni::Options.policy.allowed_private_ranges = ['10.0.0.0/24']
        decision = policy_for( 'internal.example' => ['10.0.0.4'] ).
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
            expect { policy_for( host => answers ).authorize!( Arachni::Options.url ) }.
                to raise_error(Arachni::Policy::Denied)
        end
    end

    it 'denies host, port and redirect escapes with non-secret reasons' do
        policy = policy_for(
            'example.com' => ['93.184.216.34'],
            'other.test'  => ['93.184.216.35']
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
