require "test_helper"

class ApiArchiveItemsLimitTest < ActionDispatch::IntegrationTest
  MAX = Api::V1::ArchiveItemsController::MAX_LIMIT
  ITEMS_IN_DB = MAX + 1
  QUERY = "Limit test band"

  setup do
    now = Time.current
    ArchiveItem.insert_all!(Array.new(ITEMS_IN_DB) do |i|
      { title: "Item #{i}", medium: "photo", search_comm_groups: QUERY, created_at: now, updated_at: now }
    end)
  end

  def item_count(path, params)
    get path, params: params
    assert_response :success
    response.parsed_body.size
  end

  [
    ["the public site's page size", { limit: 21 }, 21],
    ["a limit at the cap", { limit: MAX }, MAX],
    ["no limit", {}, MAX],
    ["a limit over the cap", { limit: 5_000 }, MAX],
    ["an empty limit", { limit: "" }, MAX],
    ["a zero limit", { limit: 0 }, MAX],
    ["a negative limit", { limit: -1 }, MAX],
    ["a non-numeric limit", { limit: "abc" }, MAX],
    ["an array limit", { limit: ["5"] }, MAX]
  ].each do |label, params, expected|
    test "index returns #{expected} items for #{label}" do
      assert_equal expected, item_count("/api/v1/archive_items/index", params)
    end
  end

  test "the bot's index.php path is capped too" do
    assert_equal MAX, item_count("//api/v1/archive_items/index.php", {})
  end

  test "offset still pages past the cap" do
    assert_equal 1, item_count("/api/v1/archive_items/index", { limit: MAX, offset: MAX })
  end

  test "search is capped without a limit" do
    assert_equal MAX, item_count("/api/v1/archive_items/search", { q: QUERY })
  end

  test "pages_index is capped without a limit" do
    ArchiveItem.find_each { |item| item.update!(tag_list: "Page tag") }

    assert_equal MAX, item_count("/api/v1/archive_items/pages_index", { page_tags: ["Page tag"] })
  end

  test "page counts still report every match" do
    get "/api/v1/archive_items/page_count"
    assert_equal ITEMS_IN_DB, response.parsed_body

    get "/api/v1/archive_items/search_page_count", params: { q: QUERY }
    assert_equal ITEMS_IN_DB, response.parsed_body
  end

  test "draft items are not counted toward the cap" do
    ArchiveItem.limit(MAX).update_all(draft: true)

    assert_equal 1, item_count("/api/v1/archive_items/index", {})
  end
end
