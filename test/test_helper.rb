ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...
  end
end

class ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  # Builds one of each admin record and returns their ids, for "%{item}"-style path templates.
  def create_admin_records
    @admin = User.create!(email: "admin@example.test", password: "password1", admin: true)
    @collection = Collection.create!(name: "Existing")
    @item = ArchiveItem.create!(title: "Existing", medium: "photo", collection_list: "Existing")
    { item: @item.id, collection: @collection.id,
      archive_tag: ArchiveTag.create!(name: "Existing").id, location: Location.create!(name: "Existing").id,
      person: Person.create!(name: "Existing").id, comm_group: CommGroup.create!(name: "Existing").id }
  end
end
