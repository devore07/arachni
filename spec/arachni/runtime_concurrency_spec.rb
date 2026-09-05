require 'spec_helper'

describe 'Concurrent scan runtimes' do
    before( :all ) do
        @url       = web_server_url_for :client
        @audit_url = web_server_url_for :auditor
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

    def finding_options( elements )
        scan_options( 'findings', nil, nil ).tap do |options|
            options.url = "#{@audit_url}/elem_combo"
            options.paths.checks = fixtures_path + '/signature_check/'
            options.audit.elements *elements
        end
    end

    def finding_scan( elements )
        Arachni::Framework.new(finding_options( elements )).tap do |framework|
            framework.checks.load :signature
        end
    end

    def scan_result( framework )
        framework.run
        {
            issues: framework.runtime.data.issues.map do |issue|
                [issue.name, issue.vector.type, issue.affected_input_name]
            end.sort,
            sitemap: framework.sitemap.sort,
            status:  framework.status
        }
    ensure
        framework.clean_up if framework
    end

    def spawn_ready_child
        reader, writer = IO.pipe
        pid = Process.spawn(
            RbConfig.ruby,
            '-e',
            "STDOUT.sync=true; trap('TERM'){ exit }; puts 'ready'; sleep",
            out: writer
        )
        writer.close
        raise 'Child did not start.' if reader.gets != "ready\n"
        reader.close
        pid
    end

    def process_alive?( pid )
        Process.kill 0, pid
        true
    rescue Errno::ESRCH
        false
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
        first.runtime.clean_up

        expect(second.http.request_count).to eq(second_count)
        expect(second.http.cookies.map(&:to_h)).to eq(second_cookies)
    ensure
        [first, second].compact.each do |framework|
            framework.clean_up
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

    it 'keeps proxy worker threads in their owning runtimes' do
        observed = Queue.new
        runtimes = %w(first second).map do |label|
            Arachni::Runtime.new(scan_options( label, nil, nil )).tap do |runtime|
                runtime.http.headers['X-Runtime'] = label
            end
        end
        proxies = runtimes.map do |runtime|
            runtime.activate do
                Arachni::HTTP::ProxyServer.new(
                    request_handler: proc do |request, response|
                        observed << request.headers['X-Runtime']
                        response.code = 200
                        response.body = 'ok'
                        false
                    end
                ).tap(&:start_async)
            end
        end

        proxies.map do |proxy|
            Thread.new do
                Typhoeus::Request.get @url, proxy: proxy.url
            end
        end.each(&:value)

        expect([observed.pop, observed.pop].sort).to eq(%w(first second))
    ensure
        proxies.to_a.each(&:shutdown)
    end

    it 'keeps RPC instance registries in their owning runtimes' do
        runtimes = [
            Arachni::Runtime.new(scan_options( 'first', nil, nil )),
            Arachni::Runtime.new(scan_options( 'second', nil, nil ))
        ]
        registries = runtimes.map do |runtime|
            runtime.activate { Arachni::Processes::Instances.instance }
        end

        expect(registries.first).to equal(runtimes.first.instances)
        expect(registries.last).to equal(runtimes.last.instances)
        expect(registries.first).not_to equal(registries.last)

        registries.each { |registry| expect(registry).to receive(:stop_all).once }
        runtimes.each(&:clean_up)
    end

    it 'isolates concurrent queues, findings, metrics and status' do
        first  = finding_scan([:links, :forms, :cookies])
        second = finding_scan([:links])

        pause_id = first.pause false
        expect(first.status).to eq(:paused)
        expect(second.status).to eq(:ready)
        first.resume pause_id

        Timeout.timeout( 20 ) do
            [
                Thread.new { first.run },
                Thread.new { second.run }
            ].each(&:join)
        end

        expect(first.status).to eq(:done)
        expect(second.status).to eq(:done)
        expect(first.runtime.data.framework.page_queue).
            not_to equal(second.runtime.data.framework.page_queue)
        expect(first.runtime.data.issues.size).to eq(3)
        expect(second.runtime.data.issues.size).to eq(1)
        expect(first.statistics[:http][:request_count]).
            to be > second.statistics[:http][:request_count]

        first.runtime.data.issues.clear
        expect(second.runtime.data.issues.size).to eq(1)
    ensure
        [first, second].compact.each do |framework|
            framework.clean_up
        end
    end

    it 'produces identical isolated results in parallel and sequential scans' do
        configurations = [[:links, :forms, :cookies], [:links]]

        parallel = Timeout.timeout( 20 ) do
            configurations.map do |elements|
                Thread.new { scan_result finding_scan( elements ) }
            end.map(&:value)
        end
        sequential = configurations.map do |elements|
            scan_result finding_scan( elements )
        end

        expect(parallel).to eq(sequential)
    end

    it 'restarts with a fresh runtime instead of resetting process state' do
        first  = finding_scan([:links, :forms])
        result = scan_result first
        second = finding_scan([:links, :forms])

        expect(second.runtime).not_to equal(first.runtime)
        expect(scan_result( second )).to eq(result)
    end

    it 'isolates audit limits, skip callbacks and timeout candidates' do
        runtimes = [
            Arachni::Runtime.new(scan_options( 'first', nil, nil )),
            Arachni::Runtime.new(scan_options( 'second', nil, nil ))
        ]
        check = Class.new do
            include Arachni::Check::Auditor
            def self.info
                { max_issues: 1 }
            end
        end
        candidate = Struct.new(:timeout_id).new( 'first' )

        runtimes.first.activate do
            check.issue_counter = 1
            Arachni::Element::Capabilities::Auditable.skip_like { true }
            Arachni::Element::Capabilities::Analyzable::Timeout.
                add_phase_2_candidate candidate
        end

        runtimes.last.activate do
            expect(check.issue_counter).to eq(0)
            expect(Arachni::Element::Capabilities::Auditable.skip_like_blocks).
                to be_empty
            expect(Arachni::Element::Capabilities::Analyzable::Timeout).
                not_to have_candidates
        end
    end

    it 'isolates browser metrics' do
        runtimes = [
            Arachni::Runtime.new(scan_options( 'first', nil, nil )),
            Arachni::Runtime.new(scan_options( 'second', nil, nil ))
        ]
        clusters = runtimes.map do |runtime|
            Arachni::BrowserCluster.new pool_size: 0, runtime: runtime
        end
        runtimes.each_with_index do |runtime, index|
            runtime.browser_cluster = clusters[index]
        end

        clusters.first.increment_queued_job_count
        clusters.first.increment_time_out_count

        expect(clusters.first.statistics[:queued_job_count]).to eq(1)
        expect(clusters.first.statistics[:time_out_count]).to eq(1)
        expect(clusters.last.statistics).
            to eq(Arachni::BrowserCluster.empty_statistics)
    ensure
        clusters.to_a.each(&:shutdown)
    end

    it 'releases runtime resources when preparation fails' do
        framework = Arachni::Framework.new(scan_options( 'failure', nil, nil ))
        path = framework.runtime.own_path(
            "#{framework.options.paths.tmpdir}/failure-#{framework.object_id}"
        )
        FileUtils.mkdir_p path

        queue_path = framework.runtime.activate do
            queue = framework.runtime.data.framework.page_queue
            queue.max_buffer_size = 0
            queue << 'owned'
            queue.disk.first
        end

        cluster = double 'runtime browser cluster'
        expect(cluster).to receive(:shutdown)
        framework.runtime.browser_cluster = cluster

        framework.runtime.activate do
            expect(Arachni::Processes::Manager.instance).
                to equal(framework.runtime.processes)
        end
        pid = framework.runtime.processes << spawn_ready_child
        expect(framework.http).to receive(:abort).and_call_original
        allow(framework).to receive(:prepare) do
            framework.state.running = true
            raise 'fixture failure'
        end

        expect { framework.run }.to raise_error 'fixture failure'
        expect(File.exist?( path )).to be false
        expect(File.exist?( queue_path )).to be false
        expect(process_alive?( pid )).to be false
        expect(framework.runtime.browser_cluster).to be_nil

        replacement = finding_scan([:links])
        expect(scan_result( replacement )[:issues].size).to eq(1)
    ensure
        framework.clean_up if framework
        replacement.clean_up if replacement
        Process.kill( 'KILL', pid ) if pid && process_alive?( pid )
    end

    it 'releases owned files and processes when canceled' do
        options = scan_options( 'cancel', nil, nil )
        options.url = "#{@url}/sleep"
        options.http.request_timeout = 10_000
        framework = Arachni::Framework.new options

        path = framework.runtime.own_path(
            "#{framework.options.paths.tmpdir}/cancel-#{framework.object_id}"
        )
        FileUtils.mkdir_p path
        pid = framework.runtime.processes << spawn_ready_child
        expect(framework.http).to receive(:abort).and_call_original

        scan = Thread.new { framework.run }
        Timeout.timeout( 5 ) { sleep 0.01 until framework.scanning? }
        framework.abort false
        Timeout.timeout( 15 ) { scan.join }

        expect(framework).to be_aborted
        expect(File.exist?( path )).to be false
        expect(process_alive?( pid )).to be false
    ensure
        framework.clean_up if framework
        Process.kill( 'KILL', pid ) if pid && process_alive?( pid )
    end
end
