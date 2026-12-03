class Api::V1::ArchiveItemsController < ApplicationController
  include ActiveStorage::SetCurrent
  include Rails.application.routes.url_helpers

  # The public site asks for 21 items at a time. Without a cap, one request with no
  # `limit` loads every published item and ran a web dyno out of memory (2026-12-02).
  MAX_LIMIT = 100

  def index
    archive_items = base_scope
    archive_items = filter_tags(archive_items)
    archive_items = filter_medium_and_year(archive_items)
    archive_items = archive_items.shuffle
    render json: archive_items
  end

  def page_count
    archive_items = base_scope
    archive_items = filter_tags(archive_items)
    archive_items = filter_medium_and_year(archive_items, paginate: false)

    render json: archive_items.count
  end

  def pages_index
    archive_items = base_scope.tagged_with(params[:page_tags], :any => true)
    archive_items = filter_tags(archive_items)
    archive_items = filter_medium_and_year(archive_items).order(featured_item: :desc, updated_at: :desc)

    render json: archive_items
  end

  def timeline
    cache_key = "timeline/#{params[:page_tags]}"

    timeline_items = ArchiveItem
                    .select(:id, :year, :title, :date_is_approx, :medium)
                    .where(draft: false)
                    .tagged_with(params[:page_tags], :any => true)
                    .merge(ArchiveItem.where.not(year: nil))
                    .with_attached_poster_image
                    .with_attached_medium_photos
                    .with_attached_content_files
                    .order(year: :asc)

     items_as_json = Rails.cache.fetch(cache_key, expires_in: 4.hours ) do
      timeline_items.map do |item|
        {
          id: item.id,
          year: item.year,
          title: item.title,
          date_is_approx: item.date_is_approx,
          medium: item.medium,
          poster_image_url: item.poster_image.attached? ? item.poster_image.url() : nil,
          medium_photo_url: item.medium_photos.attached? ? item.medium_photos[0].url() : nil,
          content_file_url: item.content_files.attached? ? item.content_files[0].url() : nil,
          time: Time.current
        }
      end
    end

    render json: items_as_json
  end

  def search
    archive_items = search_scope
    archive_items = filter_medium_and_year(archive_items)

    render json: archive_items
  end

  def search_page_count
    archive_items = search_scope
    archive_items = filter_medium_and_year(archive_items, paginate: false)

    render json: archive_items.count
  end

  def show
    if archive_item
      render json: archive_item
    else
      render json: archive_item.errors
    end
  end

  def tally_counts
    files_count = ActiveStorage::Attachment.where(record_type: "ArchiveItem", name: "content_files", record_id: base_scope.select(:id)).count
    collections_count = Collection.all.count

    render json: {files_count:,  collections_count:}
  end

  private

  def base_scope
    ArchiveItem.where(draft: false)
  end

  def array_param(key)
    Array(params[key]).reject(&:blank?)
  end

  def filter_tags(archive_items)
    allTags = params.slice(:tags, :locations, :comm_groups, :people, :collections).values.flatten.compact
    allTags.length > 0 ? archive_items.tagged_with(allTags, :any => true) : archive_items
  end

  def filter_medium_and_year(scope, paginate: true)
    years = array_param(:year).map(&:to_i)
    media = array_param(:medium)

    if years.any?
      year_ranges = years.map{ |y| y..(y + 9)}

      sql = year_ranges.map {"(year BETWEEN ? AND ?)"}.join("OR")
      bindings = year_ranges.flat_map { |r| [r.begin, r.end] }

      scope = scope.where(sql, *bindings)
    end

    if media.any?
      scope = scope.where(medium: media)
    end

    paginate ? scope.offset(params[:offset]).limit(page_limit) : scope
  end

  # Missing, zero, negative or non-numeric limits fall back to the cap instead of "no limit".
  def page_limit
    requested = params[:limit].to_s.to_i
    requested.positive? ? [requested, MAX_LIMIT].min : MAX_LIMIT
  end

  def search_scope
  # get items with matching tags
    if params[:page_tags] && params[:page_tags].join.empty?
      tag_archive_items = base_scope.tagged_with(params[:page_tags], :on => :tags, :any => true).search_archive_items(params[:q])
    end

    # get items with matching collections
    if params[:page_collections] && params[:page_collections].join.empty?
      collection_archive_items = base_scope.tagged_with(params[:page_collections], :on => :collections, :any => true).search_archive_items(params[:q])
    end

    archive_items =
      if tag_archive_items && collection_archive_items
        # if both item and collection items exist, combine them
        tag_archive_items.or(collection_archive_items)
      elsif tag_archive_items
        # if only one exists, use that
        filter_tags(tag_archive_items)
      elsif collection_archive_items
        filter_tags(collection_archive_items)
      else
        # if none of the above conditions are met, just search for items
        text_ids  = base_scope.search_archive_items(params[:q]).pluck(:id)
        names_ids = base_scope.search_archive_items_names(params[:q]).pluck(:id)
        base_scope.in_order_of(:id, text_ids | names_ids)
      end

      filter_tags(archive_items)
  end

  def archive_item
    @archive_item ||= ArchiveItem.where(draft: false).find(params[:id])
  end
end