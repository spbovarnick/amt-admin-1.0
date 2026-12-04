require "test_helper"
require "minitest/mock"

class RevalidatesNextCacheTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  MODELS = [
    [ArchiveItem, { title: "Item", medium: "audio" }, ->(r) { ["archive_items", "archive_item-#{r.id}"] }],
    [ArchiveTag, { name: "Tag" }, ->(_) { ["tags"] }],
    [Collection, { name: "Collection" }, ->(_) { ["collections"] }],
    [CommGroup, { name: "Group" }, ->(_) { ["comm_groups"] }],
    [Location, { name: "Place" }, ->(_) { ["locations"] }],
    [Person, { name: "Someone" }, ->(_) { ["people"] }]
  ].freeze

  UnregisteredModel = Class.new(ApplicationRecord) do
    self.table_name = "people"
    include RevalidatesNextCache

    def self.name = "UnregisteredModel"
  end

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

  MODELS.each do |model, attrs, tags_for|
    test "#{model.name} enqueues the refresh on create, update and destroy" do
      record = model.create!(attrs)
      assert_enqueued_with(job: NextRevalidationJob, args: [{ tags: tags_for.call(record), paths: [] }])

      clear_enqueued_jobs
      record.update!(attrs.merge(attrs.keys.first => "Renamed"))
      assert_enqueued_with(job: NextRevalidationJob, args: [{ tags: tags_for.call(record), paths: [] }])

      # Reload first: a record's own changes from the update above would hide a broken delete.
      clear_enqueued_jobs
      loaded = model.find(record.id)
      loaded.destroy!
      assert_enqueued_with(job: NextRevalidationJob, args: [{ tags: tags_for.call(loaded), paths: [] }])
    end

    test "#{model.name} enqueues nothing when only updated_at changed" do
      record = model.create!(attrs)
      clear_enqueued_jobs

      record.touch

      assert_no_enqueued_jobs(only: NextRevalidationJob)
    end
  end

  test "a save no longer waits on the HTTP request" do
    with_env("TARGET_DB" => "production", "NEXT_PROD_URL" => "https://example.test", "REVALIDATE_SECRET" => "s") do
      Net::HTTP.stub(:new, ->(*) { flunk "posted during the save" }) do
        Person.create!(name: "Someone")
      end
    end

    assert_enqueued_jobs 1, only: NextRevalidationJob
    assert_enqueued_with(job: NextRevalidationJob, queue: "high")
  end

  test "a model not in the registry enqueues an empty refresh" do
    UnregisteredModel.create!(name: "Someone")

    assert_enqueued_with(job: NextRevalidationJob, args: [{ tags: [], paths: [] }])
  end

  test "a registry error is reported and nothing is enqueued" do
    person = Person.new(name: "Someone")

    NextRevalidation::Registry.stub(:for, ->(_) { raise ArgumentError, "bad payload" }) do
      capturing_reports { person.save! }
    end

    assert person.persisted?
    assert_equal ["bad payload"], @reported.map(&:message)
    assert_no_enqueued_jobs(only: NextRevalidationJob)
  end

  test "an enqueue failure is reported and the save still succeeds" do
    person = Person.new(name: "Someone")

    NextRevalidationJob.stub(:perform_later, ->(**) { raise RedisClient::CannotConnectError, "redis down" }) do
      capturing_reports { person.save! }
    end

    assert person.persisted?
    assert_equal [RedisClient::CannotConnectError], @reported.map(&:class)
  end
end
