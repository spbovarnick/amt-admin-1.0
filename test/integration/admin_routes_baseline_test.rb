require "test_helper"

# Pins behavior that must survive the login-by-default change (AMT-2).
class AdminRoutesBaselineTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  SIGN_IN = "http://www.example.com/users/sign_in".freeze
  RESOURCES = { collections: :collection, archive_tags: :archive_tag, locations: :location,
                people: :person, comm_groups: :comm_group }.freeze

  # [verb, path, params]: a signed-in admin gets a 200.
  SIGNED_IN_PAGES = [
    [:get, "/"], [:get, "/users"],
    [:get, "/archive_items"], [:get, "/archive_items/new"],
    [:get, "/archive_items/%{item}/edit"], [:get, "/archive_items/%{item}/copy"],
    [:patch, "/archive_items/%{item}/update_content_files_order", { order: [] }],
    [:patch, "/archive_items/%{item}/update_medium_photos_order", { order: [] }],
    [:get, "/collections/find_by_name", { name: "Existing" }],
    *RESOURCES.flat_map do |plural, key|
      [[:get, "/#{plural}"], [:get, "/#{plural}/new"], [:get, "/#{plural}/%{#{key}}/edit"]]
    end,
    *%i[locations people comm_groups].map { |plural| [:get, "/#{plural}/%{#{RESOURCES[plural]}}.json"] }
  ].freeze

  # [verb, path, params, model whose count changes, delta]: a signed-in admin's write lands, then redirects.
  SIGNED_IN_WRITES = [
    [:post, "/archive_items", { archive_item: { title: "New", medium: "photo", collection_list: "Existing" } }, ArchiveItem, 1],
    [:patch, "/archive_items/%{item}", { archive_item: { title: "Renamed", collection_list: "Existing" } }, ArchiveItem, 0],
    [:delete, "/archive_items/%{item}", nil, ArchiveItem, -1],
    [:post, "/archive_items/export_to_csv", nil, ArchiveItem, 0],
    [:delete, "/archive_items/%{item}/delete_content_file", { content_file_id: :content_file }, ActiveStorage::Attachment, -1],
    [:delete, "/archive_items/%{item}/delete_medium_photo", { medium_photo_id: :medium_photo }, ActiveStorage::Attachment, -1],
    [:delete, "/archive_items/%{item}/delete_all_content_files", nil, ActiveStorage::Attachment, -1],
    *RESOURCES.flat_map do |plural, key|
      model = plural.to_s.classify.constantize
      [[:post, "/#{plural}", { key => { name: "New" } }, model, 1],
       [:patch, "/#{plural}/%{#{key}}", { key => { name: "Renamed" } }, model, 0],
       [:delete, "/#{plural}/%{#{key}}", nil, model, -1]]
    end
  ].freeze

  # Actions that already required a login before AMT-2.
  SIGNED_OUT_ALREADY_PROTECTED = [
    [:get, "/"], [:get, "/users"], [:get, "/some/unknown/path"],
    [:get, "/archive_items"], [:get, "/archive_items/new"], [:get, "/archive_items/%{item}/edit"],
    [:patch, "/archive_items/%{item}", { archive_item: { title: "Hacked" } }],
    [:delete, "/archive_items/%{item}"],
    [:delete, "/archive_items/%{item}/delete_content_file", { content_file_id: :content_file }],
    [:delete, "/archive_items/%{item}/delete_medium_photo", { medium_photo_id: :medium_photo }],
    [:delete, "/archive_items/%{item}/delete_poster_image"],
    [:delete, "/archive_items/%{item}/delete_all_content_files"],
    [:patch, "/archive_items/%{item}/update_content_files_order", { order: [] }],
    [:patch, "/archive_items/%{item}/update_medium_photos_order", { order: [] }],
    *RESOURCES.flat_map do |plural, key|
      [[:get, "/#{plural}"], [:get, "/#{plural}/new"], [:get, "/#{plural}/%{#{key}}/edit"],
       [:patch, "/#{plural}/%{#{key}}", { key => { name: "Hacked" } }], [:delete, "/#{plural}/%{#{key}}"]]
    end
  ].freeze

  PUBLIC_API_GETS = %w[
    /api/v1/archive_items/search /api/v1/archive_items/index /api/v1/archive_items/page_count
    /api/v1/archive_items/search_page_count /api/v1/archive_items/pages_index /api/v1/archive_items/timeline
    /api/v1/archive_items/tally_counts /api/v1/archive_items/%{item} /api/v1/locations/index
    /api/v1/locations/Existing /api/v1/tags/index /api/v1/comm_groups/index /api/v1/people/index
    /api/v1/collections/index
  ].freeze

  setup do
    @ids = create_admin_records
  end

  # Kept out of setup: attached files make the API serializers build URLs, which need a host the test env lacks.
  def attach_files
    @item.content_files.attach(io: StringIO.new("doc"), filename: "doc.txt")
    @item.medium_photos.attach(io: StringIO.new("img"), filename: "img.txt")
  end

  # Placeholder symbols in params (e.g. :content_file) become the matching attachment id.
  def request_as(verb, path, params)
    attachment_ids = { content_file: @item.content_files.first.id, medium_photo: @item.medium_photos.first.id }
    params = params&.transform_values { |v| attachment_ids.fetch(v, v) }
    send(verb, format(path, @ids), params: params)
  end

  def record_counts
    [User, Collection, ArchiveTag, Location, Person, CommGroup, ArchiveItem, ActiveStorage::Attachment].map(&:count)
  end

  SIGNED_IN_PAGES.each do |verb, path, params|
    test "signed in #{verb.upcase} #{path} responds 200" do
      sign_in @admin
      attach_files

      request_as(verb, path, params)

      assert_response :success
    end
  end

  SIGNED_IN_WRITES.each do |verb, path, params, model, delta|
    test "signed in #{verb.upcase} #{path} changes #{model} by #{delta}" do
      sign_in @admin
      attach_files

      assert_difference -> { model.count }, delta do
        request_as(verb, path, params)
      end
      assert_response :redirect
      refute_equal SIGN_IN, response.location
    end
  end

  SIGNED_OUT_ALREADY_PROTECTED.each do |verb, path, params|
    test "signed out #{verb.upcase} #{path} redirects to sign in" do
      attach_files
      before = record_counts

      request_as(verb, path, params)

      assert_redirected_to SIGN_IN
      assert_equal before, record_counts
    end
  end

  test "signed in export_to_csv queues the export for the current user" do
    sign_in @admin

    assert_enqueued_with(job: ExportArchiveItemsCsvJob, args: [@admin.id]) { post "/archive_items/export_to_csv" }
  end

  test "signed in direct upload through the item form's upload URL creates a blob" do
    sign_in @admin
    get edit_archive_item_path(@item)
    url = response.body[/data-direct-upload-url="([^"]+)"/, 1]

    assert_difference -> { ActiveStorage::Blob.count }, 1 do
      post url, as: :json, params: { blob: { filename: "a.txt", byte_size: 5,
                                             checksum: Digest::MD5.base64digest("hello"), content_type: "text/plain" } }
    end
    assert_response :success
    assert response.parsed_body.dig("direct_upload", "url").present?
  end

  test "signed out public API endpoints respond 200" do
    PUBLIC_API_GETS.each do |path|
      get format(path, @ids)

      assert_response :success, path
    end
  end

  test "signed out POST /api/v1/comments queues the email" do
    assert_enqueued_jobs 1, only: ActionMailer::MailDeliveryJob do
      post api_v1_comments_path, params: { title: "Item", comment: "Nice" }
    end
    assert_response :success
  end

  test "signed out sign-in page responds 200" do
    get new_user_session_path

    assert_response :success
  end

  # The catch-all route is drawn above /up, so the health check never reaches Rails::HealthController.
  test "signed out /up is caught by the catch-all and redirects to sign in" do
    get rails_health_check_path

    assert_redirected_to SIGN_IN
  end
end
