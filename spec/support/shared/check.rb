shared_examples_for 'check' do
    include_examples 'component'

    module Format
        include Arachni::Element::Capabilities::Mutable::Format
    end

    module Element
        include Arachni::Element
    end

    module Severity
        include Arachni::Severity
    end

    before( :all ) do
        @issues = []
        @url    = url
        @name   = name
    end

    before( :each ) do
        @f = nil
        options.url = @url

        framework.http.headers['User-Agent'] = 'arachni_user'

        options.audit.parameter_names      = true
        options.audit.with_raw_payloads    = true
        options.audit.with_extra_parameter = true

        framework.checks.clear
        framework.checks.load @name

        # Do not deduplicate, the check tests need to see everything.
        current_check.instance_eval { define_method( :skip? ) { |_| false } }

        framework.runtime.data.issues.do_not_store
        framework.runtime.data.issues.on_new_pre_deduplication do |issue|
            @issues << issue

            # Leave this here, helps us save every kind of issue in order to test
            # the reporters.
            if $spec_issues
                $spec_issues << issue
            end
        end

        Arachni::Element::Capabilities::Analyzable::Timeout.do_not_deduplicate
    end

    after( :each ) do
        @issues.clear
        process_kill_reactor
        framework.clean_up
        @f = nil
    end

    describe '.info' do
        it 'holds the right platforms' do
            expect(current_check.platforms.sort).to eq self.class.platforms.sort
        end

        it 'holds the right elements' do
            expect(current_check.info[:elements].map(&:to_s).sort).to eq(self.class.elements.map(&:to_s).sort)
        end

        context 'when it has references' do
            it 'they are absolute HTTP(S) URLs' do
                if !(current_check.info[:issue] && current_check.info[:issue][:references])
                    next
                end

                current_check.info[:issue][:references].each_value do |url|
                    uri = ::URI.parse url
                    expect(uri.absolute?).to be true
                    expect(%w[http https]).to include uri.scheme
                end
            end
        end
    end

    def self.easy_test( run_checks = true, &block )
        if self.platforms.any?
            context 'when the platform is' do
                platforms.each do |platform|
                    test_platform( platform, run_checks, &block )
                end
            end
        else
            elements.each do |element|
                test_element( element, nil, run_checks, &block )
            end
        end
    end

    def self.test_platform( platform, run_checks, &block )
        context platform do
            elements.each do |element|
                test_element( element, platform, run_checks, &block )
            end
        end
    end

    def self.test_element( element, platform, run_checks, &block )
        it "logs vulnerable #{element.type} elements" do
            run_test element, platform, run_checks, &block
        end
    end

    def run_test( element, platform, run_checks, &block )
        if !issue_count && !issue_count_per_platform &&
            !issue_count_per_element && !issue_count_per_element_per_platform
            raise 'No issue count provided via a suitable method.'
        end

        platform_url = url + platform.to_s
        options.url = run_checks ? target_url( element, platform ) : platform_url
        options.scope.include_path_patterns = options.url.split( '?', 2 ).first
        if options.url != platform_url
            framework.http.get platform_url, mode: :sync, update_cookies: true
        end
        options.policy.request_limit = 100_000
        options.policy.mutation_limit = 100_000
        options.scope.directory_depth_limit +=
            ::URI.parse( options.url ).path.count( '/' ) -
            ::URI.parse( platform_url ).path.count( '/' )
        if %w[insecure_cookies xss xss_script_context].include?( @name )
            options.scope.dom_depth_limit = 1
        elsif ![:json, :xml].include?( element.type ) &&
            !element.type.to_s.end_with?( '_dom' )

            options.scope.dom_depth_limit = 0
        end

        audit element, run_checks

        if issue_count
            expect(issues.size).to eq issue_count
        end

        if issue_count_per_platform
            expect(issues.size).to eq issue_count_per_platform[platform]
        end

        if issue_count_per_element
            expect(issues.size).to eq issue_count_per_element[element]
        end

        if issue_count_per_element_per_platform
            expect(issues.size).to eq issue_count_per_element_per_platform[platform][element]
        end

        instance_eval &block if block_given?
    end

    def issues
        @issues
    end

    def target_url( element, platform )
        target = url + platform.to_s
        return target if self.class.elements.size == 1

        path = element.type.to_s.sub( /_dom\z/, '' )
        path = 'link-template' if path == 'link_template'
        path = 'input' if path == 'ui_input'
        target = "#{target.chomp( '/' )}/#{path}"
        target << '/' if @name == 'xss_event'
        target
    end

    def issue_count
    end

    def issue_count_per_platform
    end

    def issue_count_per_element
    end

    def issue_count_per_element_per_platform
    end

    def self.platforms
        []
    end

    def self.elements
    end

    def audit( element_type, logs_issues = true )
        if !element_type.is_a?( Symbol )
            element_type = element_type.type
        end

        self.class.elements.map(&:type).each do |type|
            options.audit.skip_elements type rescue NoMethodError
        end

        if element_type.to_s.start_with? 'link_template'
            options.audit.link_templates = [
                /\/input\/(?<input>.+)\//,
                /input\|(?<input>.+)/
            ]
        else
            options.audit.elements element_type rescue NoMethodError
        end

        run

        e = element_type.to_s
        e << 's' if element_type.to_s[-1] != 's'

        e = element_type.to_s
        e = e[0...-1] if element_type.to_s[-1] == 's'

        if logs_issues && issues.any?
            # make sure we ONLY got results for the requested element type
            expect(issues.map { |i| i.vector.class.type }.uniq).to eq [e.to_sym]

            if current_check.info[:issue]
                expect(issues.map { |i| i.severity }.uniq).to eq [current_check.info[:issue][:severity]]
            end
        end
    end

    def current_check
        framework.checks.values.first
    end

    def url
        @url ||= (
                begin
                    web_server_url_for( "#{name}_check" )
                rescue
                    begin
                        web_server_url_for( name )
                    rescue
                        web_server_url_for( "#{name}_https" )
                    end
                end
        )  + '/'
    end

end
