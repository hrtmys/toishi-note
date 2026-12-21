require "test_helper"
require "fugit"

class TemporaryNoteSweepJobTest < ActiveJob::TestCase
  setup do
    @notebook = users(:one).notebooks.create!(name: "Drafts")
    @folder = @notebook.folders.create!(name: "Prompts")
  end

  def create_temp(title)
    note = @folder.notes.new(notebook: @notebook, title: title, note_type: "temp")
    note.assign_expiry("1d")
    note.save!
    note
  end

  test "deletes expired temporary notes with their images, and nothing else" do
    expired = create_temp("Expired")
    expired.images.attach(io: StringIO.new("fake image"), filename: "shot.png", content_type: "image/png")
    blob = expired.images.first.blob
    expired.update_columns(expires_at: 1.minute.ago)
    live = create_temp("Live")
    md = @folder.notes.create!(notebook: @notebook, title: "Plain", note_type: "md")

    TemporaryNoteSweepJob.perform_now

    assert_not Note.exists?(expired.id)
    assert_not ActiveStorage::Blob.exists?(blob.id)
    assert Note.exists?(live.id)
    assert Note.exists?(md.id)
  end

  test "is scheduled weekly in production" do
    config = YAML.load_file(Rails.root.join("config/recurring.yml"))["production"]["sweep_expired_temporary_notes"]

    assert_equal "TemporaryNoteSweepJob", config["class"]
    assert_equal "17 4 * * 0", Fugit.parse(config["schedule"]).to_cron_s
  end
end
