require "test_helper"
require "minitest/mock"

class NextRevalidationJobTest < ActiveJob::TestCase
  class FakeHttp
    attr_accessor :use_ssl, :open_timeout, :read_timeout, :write_timeout
    attr_reader :requests

    def initialize(error: nil)
      @error = error
      @requests = []
    end

    def request(req)
      @requests << req
      raise @error if @error

      Struct.new(:code, :body).new("200", "{}")
    end
  end

  def run_job(http, env: REVALIDATION_ENV, tags: ["people"], paths: [])
    with_env(env) do
      Net::HTTP.stub(:new, ->(*) { http }) do
        capturing_reports { NextRevalidationJob.perform_now(tags: tags, paths: paths) }
      end
    end
  end

  test "posts the tags and paths with short time limits" do
    http = FakeHttp.new

    run_job(http, tags: %w[archive_items archive_item-7], paths: ["/items/7"])

    request = http.requests.sole
    assert_equal "/api/revalidate", request.path
    assert_equal({ "tags" => %w[archive_items archive_item-7], "paths" => ["/items/7"] }, JSON.parse(request.body))
    assert http.use_ssl
    limit = NextRevalidation::Publisher::TIMEOUT_SECONDS
    assert_equal [limit, limit, limit], [http.open_timeout, http.read_timeout, http.write_timeout]
    assert_empty @reported
  end

  test "a save followed by running the job posts that model's tags" do
    http = FakeHttp.new

    with_env(REVALIDATION_ENV) do
      Net::HTTP.stub(:new, ->(*) { http }) do
        perform_enqueued_jobs { Person.create!(name: "Someone") }
      end
    end

    assert_equal({ "tags" => ["people"], "paths" => [] }, JSON.parse(http.requests.sole.body))
  end

  [
    ["revalidation is not configured", { "TARGET_DB" => nil, "REVALIDATE_SECRET" => nil }, ["people"]],
    ["the payload is empty", REVALIDATION_ENV, []]
  ].each do |label, env, tags|
    test "makes no request when #{label}" do
      http = FakeHttp.new

      assert_nil run_job(http, env: env, tags: tags)
      assert_empty http.requests
      assert_empty @reported
    end
  end

  [Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, Errno::ECONNREFUSED].each do |error|
    test "reports #{error.name} and returns nil" do
      assert_nil run_job(FakeHttp.new(error: error))
      assert_equal [error], @reported.map(&:class)
    end
  end
end
