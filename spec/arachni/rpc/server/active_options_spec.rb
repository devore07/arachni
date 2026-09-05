require 'spec_helper'

require Arachni::Options.paths.lib + 'rpc/client/instance'
require Arachni::Options.paths.lib + 'rpc/server/instance'

describe Arachni::RPC::Server::ActiveOptions do
    before( :all ) do
        @utils = Arachni::Utilities
    end

    before :each do
        @instance = instance_spawn
    end
    after :each do
        if @instance
            @instance.service.shutdown
            @instance = nil
        end
    end

    describe '#set' do
        it 'sets options by hash' do
            expect(@instance.service.cookies).to be_empty

            opts = {
                'url'   =>  'http://blah.com',
                'scope' =>  {
                    'exclude_path_patterns'   => [ 'exclude me' ],
                    'include_path_patterns'   => [ 'include me' ],
                    'redundant_path_patterns' => { 'redundant' => 3 },
                },
                'datastore' => { 'key' => 'val' },
                'http'      => {
                    'cookies'       => {
                        'name'  => 'value',
                        'name2' => 'value2'
                    },
                    'cookie_string' => 'name3=value3,name4=value4'
                }
            }

            @instance.options.set( opts )
            h = @instance.options.to_h

            expect(h['url'].to_s).to eq(@utils.normalize_url( opts['url'] ))
            expect(h['scope']['exclude_path_patterns']).to eq( opts['scope']['exclude_path_patterns'] )
            expect(h['scope']['include_path_patterns']).to eq( opts['scope']['include_path_patterns'] )
            expect(h['scope']['redundant_path_patterns']).to eq( opts['scope']['redundant_path_patterns'] )

            expect(h['datastore']).to include(opts['datastore'])

            expect(@instance.service.cookies.map { |c| Arachni::Cookie.from_rpc_data c }).to eq([
                Arachni::Cookie.new( url: opts['url'], inputs: { 'name'  => 'value' } ),
                Arachni::Cookie.new( url: opts['url'], inputs: { 'name2'  => 'value2' } ),
                Arachni::Cookie.new( url: opts['url'], inputs: { 'name3'  => 'value3' } ),
                Arachni::Cookie.new( url: opts['url'], inputs: { 'name4'  => 'value4' } )
            ])
        end

        context 'when the scan is in progress' do
            before do
                @url = web_server_url_for( :framework_multi )
                @instance.service.scan( url: @url )
            end

            it 'resets HTTP options' do
                opts = {
                    'http' => {
                        'request_concurrency' => 7
                    }
                }
                @instance.options.set( opts )

                expect(@instance.service.progress[:statistics][:http][:max_concurrency]).to eq 7
            end

            it 'removes out of scope sitemap entries' do
                Timeout.timeout( 30 ) do
                    sleep 0.25 while @instance.service.sitemap.empty?
                end

                opts = {
                    'scope' => {
                        'exclude_path_patterns' => [
                            '.'
                        ]
                    }
                }
                @instance.options.set( opts )

                expect(@instance.service.sitemap).to be_empty
            end

            it 'pushes new extend paths' do
                extend_paths = [ '/my/path/1', '/my/path/2' ]
                paths = extend_paths.map { |path| "#{@url}#{path}" }
                opts = {
                    'scope' => {
                        'extend_paths' => extend_paths
                    }
                }
                @instance.options.set( opts )

                Timeout.timeout( 30 ) do
                    sleep 0.25 until (paths - @instance.service.sitemap.keys).empty?
                end

                expect(@instance.service.sitemap).to include(*paths)
            end
        end
    end
end
