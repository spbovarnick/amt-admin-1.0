ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "minitest/mock"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...
    REVALIDATION_ENV = {
      "TARGET_DB" => "production", "NEXT_PROD_URL" => "https://example.test", "REVALIDATE_SECRET" => "s"
    }.freeze

    def with_env(vars)
      previous = vars.keys.index_with { |k| ENV[k] }
      vars.each { |k, v| ENV[k] = v }
      yield
    ensure
      previous.each { |k, v| ENV[k] = v }
    end

    def capturing_reports(&block)
      @reported = []
      Appsignal.stub(:report_error, ->(e) { @reported << e }, &block)
    end
  end
end
