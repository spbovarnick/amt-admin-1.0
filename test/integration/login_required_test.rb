require "test_helper"

# Admin actions that must require a login.
class LoginRequiredTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  # [verb, path, params]
  LOGIN_REQUIRED = [
    [:post, "/archive_items", { archive_item: { title: "New", medium: "photo", collection_list: "Existing" } }],
    [:get, "/archive_items/%{item}"],
    [:get, "/archive_items/%{item}/copy"],
    [:get, "/archive_items/%{item}/create_uid_pdf"],
    [:post, "/archive_items/export_to_csv"],
    [:get, "/collections/find_by_name", { name: "Existing" }],
    [:get, "/users/sign_up"],
    [:get, "/users/cancel"],
    [:get, "/users/edit"],
    [:put, "/users", { user: { email: "changed@example.test" } }],
    [:delete, "/users"],
    [:post, "/users",
     { user: { email: "new@example.test", password: "password1", password_confirmation: "password1" } }],
    *RESOURCES.flat_map do |plural, key|
      [[:post, "/#{plural}", { key => { name: "New" } }], [:get, "/#{plural}/%{#{key}}"]]
    end
  ].freeze

  setup { @ids = create_admin_records }

  LOGIN_REQUIRED.each do |verb, path, params|
    test "signed out #{verb.upcase} #{path} now redirects to sign in" do
      before = record_counts(ActiveStorage::Blob)

      assert_no_enqueued_jobs { send(verb, format(path, @ids), params: params) }

      assert_redirected_to SIGN_IN
      assert_equal before, record_counts(ActiveStorage::Blob)
    end
  end

  test "signed out JSON request gets 401 instead of a redirect" do
    get "/collections/find_by_name", params: { name: "Existing" }, as: :json

    assert_response :unauthorized
  end

  # The browser's upload script sends X-Requested-With; a scripted request might not.
  [{ "X-Requested-With" => "XMLHttpRequest" }, {}].each do |headers|
    test "signed out direct upload with headers #{headers} gets 401 and creates no blob" do
      assert_no_difference -> { ActiveStorage::Blob.count } do
        direct_upload(headers: headers)
      end

      assert_response :unauthorized
    end
  end

  test "the form's direct upload URL routes to the login-checked controller" do
    sign_in @admin
    url = form_direct_upload_url(@item)

    assert_recognizes({ controller: "direct_uploads", action: "create" }, { path: url, method: :post })
  end

  test "signed in non-admin is sent away from user registration, not given a 500" do
    sign_in User.create!(email: "staff@example.test", password: "password1", admin: false)

    get "/users/sign_up"

    assert_redirected_to archive_items_path
  end
end
