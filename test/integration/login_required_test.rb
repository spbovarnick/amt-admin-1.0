require "test_helper"

# Actions that were reachable signed out before AMT-2. Behavior that must not change lives in
# admin_routes_baseline_test.rb.
class LoginRequiredTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  SIGN_IN = "http://www.example.com/users/sign_in".freeze
  RESOURCES = { collections: :collection, archive_tags: :archive_tag, locations: :location,
                people: :person, comm_groups: :comm_group }.freeze

  # [verb, path, params]
  PREVIOUSLY_OPEN = [
    [:post, "/archive_items", { archive_item: { title: "New", medium: "photo", collection_list: "Existing" } }],
    [:get, "/archive_items/%{item}"],
    [:get, "/archive_items/%{item}/copy"],
    [:get, "/archive_items/%{item}/create_uid_pdf"],
    [:post, "/archive_items/export_to_csv"],
    [:get, "/collections/find_by_name", { name: "Existing" }],
    [:get, "/users/sign_up"],
    [:get, "/users/cancel"],
    [:post, "/users", { user: { email: "new@example.test", password: "password1", password_confirmation: "password1" } }],
    *RESOURCES.flat_map do |plural, key|
      [[:post, "/#{plural}", { key => { name: "New" } }], [:get, "/#{plural}/%{#{key}}"]]
    end
  ].freeze

  setup { @ids = create_admin_records }

  def record_counts
    [User, Collection, ArchiveTag, Location, Person, CommGroup, ArchiveItem, ActiveStorage::Blob].map(&:count)
  end

  def direct_upload(url: rails_direct_uploads_path, headers: {})
    post url, headers: headers, as: :json,
              params: { blob: { filename: "a.txt", byte_size: 5,
                                checksum: Digest::MD5.base64digest("hello"), content_type: "text/plain" } }
  end

  PREVIOUSLY_OPEN.each do |verb, path, params|
    test "signed out #{verb.upcase} #{path} now redirects to sign in" do
      before = record_counts

      assert_no_enqueued_jobs { send(verb, format(path, @ids), params: params) }

      assert_redirected_to SIGN_IN
      assert_equal before, record_counts
    end
  end

  test "signed out JSON request gets 401 instead of a redirect" do
    get "/collections/find_by_name", params: { name: "Existing" }, as: :json

    assert_response :unauthorized
  end

  test "signed out direct upload gets 401 and creates no blob" do
    assert_no_difference -> { ActiveStorage::Blob.count } do
      direct_upload(headers: { "X-Requested-With" => "XMLHttpRequest" })
    end

    assert_response :unauthorized
  end

  test "the form's direct upload URL routes to the login-checked controller" do
    sign_in @admin
    get edit_archive_item_path(@item)
    url = response.body[/data-direct-upload-url="([^"]+)"/, 1]

    assert_recognizes({ controller: "direct_uploads", action: "create" }, { path: url, method: :post })
  end

  test "signed in non-admin is sent away from user registration, not given a 500" do
    sign_in User.create!(email: "staff@example.test", password: "password1", admin: false)

    get "/users/sign_up"

    assert_redirected_to archive_items_path
  end
end
