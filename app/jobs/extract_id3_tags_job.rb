class ExtractId3TagsJob < ApplicationJob
  queue_as :default

  class AnalysisNotFinished < StandardError; end

  # ActiveStorage::AnalyzeJob saves the metadata it read at the start, wiping tags written while it runs.
  # Production analysis took 6.3 s at most (AppSignal, Nov 24 to Dec 2, 2026), so 5 retries 10 s apart is ample.
  ANALYSIS_WAIT = 10.seconds
  MAX_ATTEMPTS = 6

  def perform(archive_item_id)
    item = ArchiveItem.find_by(id: archive_item_id)
    return unless item

    if item.awaiting_analysis?
      return retry_job(wait: ANALYSIS_WAIT) if executions < MAX_ATTEMPTS

      # The analyzer may still overwrite these tags; report it so a lost tag is visible.
      Appsignal.report_error(AnalysisNotFinished.new("ArchiveItem##{item.id}: tagging before file analysis finished"))
    end

    item.extract_id3_tags!
  end
end
