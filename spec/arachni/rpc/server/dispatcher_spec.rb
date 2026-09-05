require 'spec_helper'
require 'fileutils'

require "#{Arachni::Options.paths.lib}/rpc/server/dispatcher"

describe Arachni::RPC::Server::Dispatcher do
    def light_dispatcher_spawn( options = {} )
        dispatcher_light_spawn( options.merge( fork: true ) )
    end

    def dispatch_when_available( dispatcher )
        job = nil
        sleep 0.1 until (job = dispatcher.dispatch)
        job
    end

    before( :all ) do
        @job_info_keys  = %w(token pid port url owner birthdate starttime helpers currtime age runtime)
        @node_info_keys = %w(url pipe_id weight nickname cost)
    end

    after( :each )  do
        dispatcher_killall
        reset_options
    end

    describe '#alive?' do
        it 'returns true' do
            expect(light_dispatcher_spawn.alive?).to eq(true)
        end
    end

    describe '#preferred' do
        context 'when the dispatcher is a grid member' do
            it 'returns the URL of least burdened Dispatcher' do
                dispatcher = light_dispatcher_spawn( weight: 1 )
                light_dispatcher_spawn( weight: 2, neighbour: dispatcher.url )
                light_dispatcher_spawn( weight: 3, neighbour: dispatcher.url )

                expect(dispatcher.preferred).to eq(dispatcher.url)
            end
        end

        context 'when the dispatcher is not a grid member' do
            it 'returns the URL of the Dispatcher' do
                dispatcher = light_dispatcher_spawn
                expect(dispatcher.preferred).to eq(dispatcher.url)
            end
        end
    end

    describe '#handlers' do
        it 'returns an array of loaded handlers' do
            Arachni::Options.paths.services = "#{fixtures_path}services/"
            expect(light_dispatcher_spawn.services.include?( 'echo' )).to be_truthy
        end
    end

    describe '#dispatch' do
        it 'does not leak Instances' do
            dispatcher = light_dispatcher_spawn

            times = 20
            times.times do
                Arachni::Processes::Manager.kill(
                    dispatch_when_available( dispatcher )['pid']
                )
            end

            expect(dispatcher.jobs.size).to eq(times)
        end

        context 'when Options#dispatcher_external_address has been set' do
            it 'advertises that address' do
                address = '127.0.0.1'
                dispatcher = light_dispatcher_spawn( external_address: address )
                expect(dispatcher.dispatch['url']).to start_with "#{address}:"
            end
        end
        context 'when not a Grid member' do
            it 'returns valid Instance info' do
                info = light_dispatcher_spawn.dispatch

                %w(token pid port url owner birthdate starttime helpers).each do |k|
                    expect(info[k]).to be_truthy
                end

                instance = instance_connect( info['url'], info['token'] )
                expect(instance.service.alive?).to be_truthy
            end
            it 'assigns an optional owner' do
                owner = 'blah'
                expect(light_dispatcher_spawn.dispatch( owner )['owner']).to eq(owner)
            end
            context 'when the pool is empty' do
                it 'returns false' do
                    dispatcher = light_dispatcher_spawn
                    expect(dispatcher.dispatch).to be_kind_of Hash
                    expect(dispatcher.dispatch).to be_falsey
                end

                it 'replenishes the pool' do
                    dispatcher = light_dispatcher_spawn
                    expect(dispatcher.dispatch).to be_kind_of Hash
                    expect(dispatcher.dispatch).to be_falsey

                    hash = nil
                    Timeout.timeout 10 do
                        loop do
                            break if (hash = dispatcher.dispatch).is_a? Hash
                        end
                    end

                    expect(hash).to be_kind_of Hash
                end
            end
        end

        context 'when a Grid member' do
            it 'returns Instance info from the least burdened Dispatcher' do
                d1 = light_dispatcher_spawn(
                    address: '127.0.0.1',
                    weight:  3
                )

                d2 = light_dispatcher_spawn(
                    address:   '127.0.0.2',
                    weight:    2,
                    neighbour: d1.url
                )

                d3 = light_dispatcher_spawn(
                    address:   '127.0.0.3',
                    weight:    1,
                    neighbour: d1.url
                )
                preferred = d3.url.split( ':' ).first

                expect(dispatch_when_available( d3 )['url'].split( ':' ).first).to eq(preferred)
                expect(%W{127.0.0.3 127.0.0.2}).
                    to include dispatch_when_available( d1 )['url'].split( ':' ).first
                expect(dispatch_when_available( d2 )['url'].split( ':' ).first).to eq(preferred)
                expect(%W{127.0.0.1 127.0.0.3}).
                    to include dispatch_when_available( d3 )['url'].split( ':' ).first
                expect(%W{127.0.0.2 127.0.0.3}).
                    to include dispatch_when_available( d3 )['url'].split( ':' ).first
                expect(%W{127.0.0.2 127.0.0.3}).
                    to include dispatch_when_available( d1 )['url'].split( ':' ).first
            end

            context 'when the load-balance option is set to false' do
                it 'returns an Instance from the requested Dispatcher' do
                    d1 = light_dispatcher_spawn(
                        address: '127.0.0.1',
                        weight:  1,
                    )

                    light_dispatcher_spawn(
                        address:   '127.0.0.2',
                        weight:    1,
                        neighbour: d1.url
                    )

                    d3 = light_dispatcher_spawn(
                        address:   '127.0.0.3',
                        weight:    9,
                        neighbour: d1.url
                    )

                    expect(d3.dispatch( nil, {}, false )['url'].
                        split( ':' ).first).to eq('127.0.0.3')
                end
            end
        end
    end

    describe '#job' do
        it 'returns proc info by PID' do
            dispatcher = light_dispatcher_spawn

            job = dispatcher.dispatch
            info = dispatcher.job( job['pid'] )
            @job_info_keys.each do |k|
                expect(info[k]).to be_truthy
            end
        end
    end

    describe '#jobs' do
        it 'returns proc info by PID for all jobs' do
            dispatcher = light_dispatcher_spawn

            dispatcher.jobs.each do |job|
                @job_info_keys.each do |k|
                    expect(job[k]).to be_truthy
                end
            end
        end
    end

    describe '#running_jobs' do
        it 'returns proc info for running jobs' do
            dispatcher = light_dispatcher_spawn

            3.times { dispatch_when_available dispatcher }

            expect(dispatcher.running_jobs.size).to eq(3)
        end
    end

    describe '#finished_jobs' do
        it 'returns proc info for finished jobs' do
            dispatcher = light_dispatcher_spawn

            3.times do
                Arachni::Processes::Manager.kill(
                    dispatch_when_available( dispatcher )['pid']
                )
            end

            expect(dispatcher.finished_jobs.size).to eq(3)
        end
    end

    describe '#workload_score' do
        it 'returns a float signifying the amount of workload' do
            dispatcher = light_dispatcher_spawn( weight: 4 )

            expect(dispatcher.workload_score).to eq(
                ((dispatcher.running_jobs.size + 1) * 4).to_f
            )
        end
    end

    describe '#statistics' do
        it 'returns general statistics' do
            dispatcher = light_dispatcher_spawn

            dispatcher.dispatch
            jobs = dispatcher.jobs
            Arachni::Processes::Manager.kill( jobs.first['pid'] )

            stats = dispatcher.statistics

            %w(running_jobs finished_jobs init_pool_size node consumed_pids
                neighbours snapshots).each do |k|
                expect(stats[k]).to be_truthy
            end

            finished = stats['finished_jobs']
            expect(finished.size).to eq(1)

            expect(stats['neighbours'].is_a?( Array )).to be_truthy

            expect(stats['node'].delete( 'score' )).to eq(dispatcher.workload_score)
            expect(stats['node'].keys).to eq(@node_info_keys)
        end

        context 'when there are scan snapshots' do
            it 'lists them' do
                dispatcher = light_dispatcher_spawn
                info = dispatcher.dispatch

                instance = Arachni::RPC::Client::Instance.new(
                    Arachni::Options.instance, info['url'], info['token']
                )

                instance.service.scan(
                    url:             web_server_url_for( :framework_multi ),
                    browser_cluster: { pool_size: 0 }
                )

                Timeout.timeout 20 do
                    sleep 1 while instance.service.status != :scanning
                end

                instance.service.suspend

                Timeout.timeout 20 do
                    sleep 1 while instance.service.status != :suspended
                end

                snapshot_path = instance.service.snapshot_path
                instance.service.shutdown

                expect(dispatcher.statistics['snapshots']).to include snapshot_path
            end
        end

        context "when #{Arachni::OptionGroups::Dispatcher}#external_address has been set" do
            it 'advertises that address' do
                address = '127.0.0.1'
                dispatcher = light_dispatcher_spawn( external_address: address )
                expect(dispatcher.statistics['node']['url']).to start_with "#{address}:"
            end
        end
    end

    describe '#log' do
        it 'returns the contents of the log file' do
            expect(light_dispatcher_spawn.log).to be_truthy
        end
    end

end
