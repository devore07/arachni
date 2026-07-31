require 'spec_helper'

describe 'Concurrent scan runtimes' do
    before( :all ) do
        @url = web_server_url_for :client
    end

    def scan_options( label, username, password )
        Arachni::Options.copy.tap do |options|
            options.url = "#{@url}/auth/simple-chars"
            options.scope.page_limit = 1
            options.scope.dom_depth_limit = 0
            options.browser_cluster.pool_size = 0
            options.do_not_fingerprint
            options.http.authentication_username = username
            options.http.authentication_password = password
            options.http.cookies = { 'runtime' => label }
        end
    end

    it 'isolates concurrent HTTP scans, sessions and cleanup' do
        first = Arachni::Framework.new(
            scan_options( 'first', 'username', 'password' )
        )
        second = Arachni::Framework.new(
            scan_options( 'second', 'wrong', 'credentials' )
        )

        first.session.configure url: 'http://first.example/', inputs: { user: 'first' }
        second.session.configure url: 'http://second.example/', inputs: { user: 'second' }

        first.runtime.activate do
            first.http.get "#{@url}/", mode: :sync
        end
        expect(first.http.request_count).to eq(1)
        expect(second.http.request_count).to eq(0)

        Timeout.timeout( 15 ) do
            [
                Thread.new { first.run },
                Thread.new { second.run }
            ].each(&:join)
        end

        expect(first.sitemap.values).to include(200)
        expect(second.sitemap.values).to include(401)
        expect(first.http.cookies.map(&:value)).to include('first')
        expect(second.http.cookies.map(&:value)).to include('second')
        expect(first.http).not_to equal(second.http)
        expect(first.http.request_count).to be > second.http.request_count

        second_count   = second.http.request_count
        second_cookies = second.http.cookies.map(&:to_h)
        first.reset

        expect(second.http.request_count).to eq(second_count)
        expect(second.http.cookies.map(&:to_h)).to eq(second_cookies)
    ensure
        [first, second].compact.each do |framework|
            framework.clean_up
            framework.reset
        end
    end

    it 'isolates proxy request construction' do
        runtimes = [
            Arachni::Runtime.new(scan_options( 'first', 'one', 'one' )),
            Arachni::Runtime.new(scan_options( 'second', 'two', 'two' ))
        ]

        requests = runtimes.each_with_index.map do |runtime, index|
            Thread.new do
                runtime.activate do
                    runtime.options.http.proxy_host = "proxy-#{index}.example"
                    runtime.options.http.proxy_port = 8000 + index
                    Arachni::HTTP::Request.new( url: @url ).to_typhoeus.options
                end
            end
        end.map(&:value)

        expect(requests.map { |request| request[:proxy] }).
            to eq(['proxy-0.example:8000', 'proxy-1.example:8001'])
        expect(requests.map { |request| request[:userpwd] }).
            to eq(['one:one', 'two:two'])
    end
end
