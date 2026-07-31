require 'spec_helper'

describe Arachni::TrustedLocal do
    before do
        @previous_opt_in = ENV.delete( described_class::ENV_KEY )
        Arachni::Options.paths.plugins =
            "#{Arachni::Options.paths.root}/components/plugins/"
        @framework       = Arachni::Framework.new
        @profile         = "#{Dir.tmpdir}/arachni-trusted-local-profile.yml"
        @legacy_profile  = "#{Dir.tmpdir}/arachni-trusted-local-legacy-profile.yml"
        @snapshot        = "#{Dir.tmpdir}/arachni-trusted-local-snapshot.afs"

        Arachni::Options.save( @profile )
        IO.write @legacy_profile, "--- !ruby/object:Object {}\n"
        Arachni::Snapshot.dump( @snapshot )
    end

    after do
        @framework.reset
        Arachni::Snapshot.reset
        reset_options
        FileUtils.rm_f [@profile, @legacy_profile, @snapshot]

        if @previous_opt_in
            ENV[described_class::ENV_KEY] = @previous_opt_in
        else
            ENV.delete described_class::ENV_KEY
        end
    end

    it 'loads supported primitive profiles without an unsafe opt-in' do
        expect(Arachni::Options.load( @profile )).to eq(Arachni::Options.instance)
    end

    it 'rejects object-tagged profiles even after an unsafe opt-in' do
        ENV[described_class::ENV_KEY] = '1'

        expect {
            Arachni::Options.load @legacy_profile
        }.to raise_error Arachni::Support::SafeYAML::Error,
                         /Unsupported YAML tag.*migrate/
    end

    it 'allows the safe snapshot format by default' do
        expect(Arachni::Snapshot.load( @snapshot )).to eq(Arachni::Snapshot)
    end

    it 'denies code-execution plug-ins by default' do
        %w(exec script login_script).each do |plugin|
            expect {
                @framework.plugins.load plugin
            }.to raise_error described_class::Error, /#{plugin}.*ARACHNI_TRUSTED_LOCAL_UNSAFE=1/
        end
    end

    it 'allows reviewed local code inputs after explicit opt-in' do
        ENV[described_class::ENV_KEY] = '1'

        expect(
            @framework.plugins.load( %w(exec script login_script) )
        ).to eq(%w(exec script login_script))
    end
end
