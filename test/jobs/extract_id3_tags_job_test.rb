require "test_helper"
require "minitest/mock"

class ExtractId3TagsJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  # Smallest valid ID3v2.3 tag: a single TIT2 (title) frame, followed by non-audio filler.
  ID3_BYTES = begin
    text = "\x00Song Title".b
    frame = "TIT2".b + [text.bytesize].pack("N") + "\x00\x00".b + text
    "ID3\x03\x00\x00".b + [0, 0, 0, frame.bytesize].pack("C4") + frame + ("\x00".b * 256)
  end

  FILE_KINDS = {
    untagged: {},
    tagged: { metadata: { "id3" => { "title" => "Already" } } },
    pdf: { filename: "notes.pdf", content_type: "application/pdf" }
  }.freeze

  def file(kind = :untagged, **attrs)
    { io: StringIO.new(ID3_BYTES), filename: "clip.mp3", content_type: "audio/mpeg", identify: false,
      **FILE_KINDS.fetch(kind), **attrs }
  end

  def create_item(files = [])
    ArchiveItem.create!(title: "Item", medium: "audio", content_files: files)
  end

  def id3_jobs
    enqueued_jobs.select { |job| job[:job] == ExtractId3TagsJob }
  end

  def blob_of(item)
    item.reload.content_files.first.blob
  end

  def mark_analyzed(item)
    item.content_files.each { |f| f.blob.update!(metadata: f.blob.metadata.merge("analyzed" => true)) }
  end

  {
    "no files" => [[], 0],
    "non-audio only" => [[:pdf], 0],
    "already-tagged audio" => [[:tagged], 0],
    "untagged audio" => [[:untagged], 1],
    "mixed tagged and untagged audio" => [%i[tagged untagged], 1]
  }.each do |label, (kinds, expected)|
    test "creating an item with #{label} enqueues #{expected} id3 job(s)" do
      create_item(kinds.map { |kind| file(kind) })

      assert_equal expected, id3_jobs.size
    end
  end

  test "saving an item whose audio is already tagged enqueues nothing" do
    item = create_item([file(:tagged)])

    assert_no_enqueued_jobs(only: ExtractId3TagsJob) { item.update!(title: "Renamed") }
  end

  test "batch-adding audio files in one save enqueues one job that tags every file" do
    item = create_item

    item.update!(content_files: Array.new(3) { |i| file(filename: "clip#{i}.mp3") })

    assert_equal 1, id3_jobs.size
    assert_enqueued_with(job: ExtractId3TagsJob, args: [item.id])
    mark_analyzed(item)
    perform_enqueued_jobs(only: ExtractId3TagsJob)
    assert_equal [{ "title" => "Song Title" }] * 3, item.reload.content_files_id3_tags
  end

  test "job does nothing when the item was deleted before it ran" do
    item = create_item([file])
    item.destroy!
    clear_enqueued_jobs

    assert_nothing_raised { ExtractId3TagsJob.perform_now(item.id) }
    assert_no_enqueued_jobs(only: ExtractId3TagsJob)
  end

  test "job waits while the audio is still being analyzed, so the analyzer's stale write can't wipe the tags" do
    item = create_item([file])
    in_flight_analysis = ActiveStorage::Blob.find(blob_of(item).id) # AnalyzeJob loads its copy before downloading

    clear_enqueued_jobs
    ExtractId3TagsJob.perform_now(item.id)

    assert_enqueued_with(job: ExtractId3TagsJob, args: [item.id])
    refute blob_of(item).metadata.key?("id3")

    in_flight_analysis.analyze
    ExtractId3TagsJob.perform_now(item.id)

    metadata = blob_of(item).metadata
    assert_equal({ "title" => "Song Title" }, metadata["id3"])
    assert_equal true, metadata["analyzed"]
  end

  { "still being analyzed" => [false, [ExtractId3TagsJob::AnalysisNotFinished]],
    "already analyzed" => [true, []] }.each do |label, (analyzed, expected_reports)|
    test "on the last attempt, a file #{label} is tagged and AppSignal gets #{expected_reports.size} report(s)" do
      item = create_item([file])
      mark_analyzed(item) if analyzed
      job = ExtractId3TagsJob.new(item.id)
      job.executions = ExtractId3TagsJob::MAX_ATTEMPTS - 1
      reported = []

      clear_enqueued_jobs
      Appsignal.stub(:report_error, ->(e) { reported << e }) { job.perform_now }

      assert_no_enqueued_jobs(only: ExtractId3TagsJob)
      assert_equal({ "title" => "Song Title" }, blob_of(item).metadata["id3"])
      assert_equal expected_reports, reported.map(&:class)
    end
  end

  test "keys written by the analyzer while tags are being parsed survive the id3 write" do
    item = create_item([file])
    blob = blob_of(item)
    real_parse = item.method(:parse_id3_tag)
    analyzer_finishes = lambda do |b|
      ActiveStorage::Blob.find(blob.id).update!(metadata: blob.metadata.merge("analyzed" => true, "duration" => 1.5))
      real_parse.call(b)
    end

    item.stub(:parse_id3_tag, analyzer_finishes) { item.extract_id3_tags! }

    metadata = blob_of(item).metadata
    assert_equal [true, 1.5, { "title" => "Song Title" }], metadata.values_at("analyzed", "duration", "id3")
  end

  test "extract_id3_tags! tags only untagged audio and keeps going after a file it can't read" do
    item = create_item([file(filename: "broken.mp3"), file(:tagged, filename: "tagged.mp3"), file(:pdf), file])
    broken = item.content_files.find { |f| f.filename.to_s == "broken.mp3" }.blob
    ActiveStorage::Blob.service.delete(broken.key)
    reported = []

    Appsignal.stub(:report_error, ->(e) { reported << e }) { item.reload.extract_id3_tags! }

    tags = item.reload.content_files.to_h { |f| [f.filename.to_s, f.blob.metadata["id3"]] }
    assert_equal({ "broken.mp3" => nil, "tagged.mp3" => { "title" => "Already" },
                   "notes.pdf" => nil, "clip.mp3" => { "title" => "Song Title" } }, tags)
    assert_equal [ActiveStorage::FileNotFoundError], reported.map(&:class)
  end

  test "job reports a file it can't read to AppSignal and leaves it untagged" do
    item = create_item([file])
    mark_analyzed(item)
    ActiveStorage::Blob.service.delete(blob_of(item).key)
    reported = []

    Appsignal.stub(:report_error, ->(e) { reported << e }) { ExtractId3TagsJob.perform_now(item.id) }

    assert_equal [ActiveStorage::FileNotFoundError], reported.map(&:class)
    refute blob_of(item).metadata.key?("id3")
  end
end
