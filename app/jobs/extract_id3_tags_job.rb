class ExtractId3TagsJob < ApplicationJob
  queue_as :default

  # ActiveStorage::AnalyzeJob writes a metadata copy it loaded before downloading the file, so an "id3" key added
  # mid-analysis gets wiped. Waiting until it's done avoids that; after the last attempt we assume it's never coming.
  ANALYSIS_WAIT = 15.seconds
  MAX_ATTEMPTS = 20

  def perform(archive_item_id)
    item = ArchiveItem.find_by(id: archive_item_id)
    return unless item

    if executions < MAX_ATTEMPTS && item.untagged_audio_blobs.any? { |blob| !blob.analyzed? }
      retry_job(wait: ANALYSIS_WAIT)
    else
      item.extract_id3_tags!
    end
  end
end
