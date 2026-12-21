require "test_helper"

class TemporaryNoteTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @notebook = @user.notebooks.create!(name: "Drafts")
    @folder = @notebook.folders.create!(name: "Prompts")
  end

  def create_temp(title: "Draft", content: "", expiry: "1w", expires_at: nil)
    note = @folder.notes.new(notebook: @notebook, title: title, note_type: "temp", content: content)
    note.assign_expiry(expiry, expires_at)
    note.save!
    note
  end

  test "a new temporary note defaults to one week from now" do
    freeze_time do
      note = Note.create_in_folder!(folder: @folder, notebook: @notebook, note_type: "temp", content: "", expiry: Note::DEFAULT_EXPIRY)

      assert_equal 1.week.from_now, note.expires_at
      assert_equal "1w", note.expiry_duration
      assert_equal Note.default_title_for("temp"), note.title
    end
  end

  test "a temporary note needs a time limit" do
    note = @folder.notes.new(notebook: @notebook, title: "No limit", note_type: "temp")

    assert_not note.valid?
    assert note.errors.added?(:expires_at, :blank)
  end

  test "an unknown duration key is refused instead of guessed" do
    note = @folder.notes.new(notebook: @notebook, title: "Bogus", note_type: "temp")
    note.assign_expiry("1y")

    assert_not note.valid?
  end

  test "a custom time in the past, or exactly now, is refused" do
    freeze_time do
      [ 1.minute.ago, Time.current ].each do |time|
        note = @folder.notes.new(notebook: @notebook, title: "Past", note_type: "temp")
        note.assign_expiry("custom", time.iso8601)

        assert_not note.valid?, "#{time} should be refused"
      end
    end
  end

  test "an unparseable custom time is refused" do
    note = @folder.notes.new(notebook: @notebook, title: "Garbage", note_type: "temp")
    note.assign_expiry("custom", "tomorrow-ish'; DROP TABLE notes;--")

    assert_nil note.expires_at
    assert_not note.valid?
  end

  test "a custom time keeps the browser's offset" do
    note = create_temp(expiry: "custom", expires_at: "2030-01-02T03:04:00+09:00")

    assert_equal Time.utc(2030, 1, 1, 18, 4), note.expires_at
    assert_nil note.expiry_duration
    assert_equal "custom", note.expiry_choice
  end

  test "a duration slides from each content edit, but not from a title edit or a read" do
    note = travel_to(Time.utc(2030, 1, 1)) { create_temp(expiry: "1d") }

    travel_to(Time.utc(2030, 1, 1, 12)) do
      note.update!(title: "Renamed")
      assert_equal Time.utc(2030, 1, 2), note.reload.expires_at

      Note.find(note.id).content
      note.update!(content: "edited")
      assert_equal Time.utc(2030, 1, 2, 12), note.reload.expires_at
    end
  end

  test "a month counts calendar months" do
    note = travel_to(Time.utc(2030, 1, 31)) { create_temp(expiry: "1m") }

    assert_equal Time.utc(2030, 2, 28), note.expires_at
  end

  test "a fixed custom time never moves on a content edit" do
    note = create_temp(expiry: "custom", expires_at: 3.days.from_now.iso8601)
    fixed = note.expires_at

    travel 1.day do
      note.update!(content: "still fixed")
    end

    assert_equal fixed, note.reload.expires_at
  end

  test "live hides only temporary notes whose time has passed" do
    md = @folder.notes.create!(notebook: @notebook, title: "Plain", note_type: "md")
    live = create_temp(title: "Live")
    expired = create_temp(title: "Expired")
    expired.update_columns(expires_at: 1.second.ago)

    assert_equal [ md, live ].sort, Note.live.where(folder: @folder).sort
    assert_equal [ expired ], Note.expired.to_a
  end

  test "a temporary note is hidden the moment its time passes, with no job involved" do
    note = travel_to(Time.utc(2030, 1, 1)) { create_temp(expiry: "1d") }

    travel_to(Time.utc(2030, 1, 1, 23, 59, 59)) { assert_includes @user.notes.reload, note }
    travel_to(Time.utc(2030, 1, 2)) { assert_not_includes @user.notes.reload, note }
  end

  test "User, Notebook and Folder#notes all leave expired temporary notes out" do
    note = create_temp
    note.update_columns(expires_at: 1.minute.ago)

    assert_not @user.notes.exists?(note.id)
    assert_not @notebook.notes.exists?(note.id)
    assert_not @folder.notes.exists?(note.id)
    assert_not @user.notebooks.includes(folders: :notes).first.folders.first.notes.include?(note)
  end

  test "deleting a folder or notebook still deletes its expired temporary notes" do
    note = create_temp
    note.update_columns(expires_at: 1.minute.ago)
    @folder.destroy!
    assert_not Note.exists?(note.id)

    other_folder = @notebook.folders.create!(name: "Other")
    other = other_folder.notes.new(notebook: @notebook, title: "Other", note_type: "temp")
    other.assign_expiry("1d")
    other.save!
    other.update_columns(expires_at: 1.minute.ago)
    @notebook.destroy!
    assert_not Note.exists?(other.id)
  end

  test "moving a folder to another notebook carries its expired temporary notes along" do
    note = create_temp
    note.update_columns(expires_at: 1.minute.ago)
    target = @user.notebooks.create!(name: "Target")

    @folder.move_to!(target)

    assert_equal target.id, note.reload.notebook_id
  end

  test "temporary notes auto-title from their first line, like Markdown notes" do
    note = create_temp(title: Note.default_title_for("temp"))
    note.update!(content: "\nPrompt for the essay\nmore")

    assert_equal "Prompt for the essay", note.title
  end

  test "saving as a Markdown note keeps the title and clears the time limit" do
    note = create_temp(title: "Message to my teacher", content: "Dear teacher")
    note.update!(title_customized: true)

    note.save_as_markdown!

    note.reload
    assert note.md?
    assert_equal "Message to my teacher", note.title
    assert_nil note.expires_at
    assert_nil note.expiry_duration
    assert_equal @folder, note.folder
  end

  test "the sidebar section lists soonest to expire first" do
    later = create_temp(title: "Later", expiry: "1m")
    sooner = create_temp(title: "Sooner", expiry: "1d")

    assert_equal [ sooner, later ], @user.notes.temporary_by_expiry.to_a
  end

  test "Send to Scrap's picker lists Scrap notes most recently viewed first, never-viewed last" do
    never = @folder.notes.create!(notebook: @notebook, title: "Never", note_type: "scrap")
    old = @folder.notes.create!(notebook: @notebook, title: "Old", note_type: "scrap", last_viewed_at: 2.days.ago)
    recent = @folder.notes.create!(notebook: @notebook, title: "Recent", note_type: "scrap", last_viewed_at: 1.hour.ago)
    @folder.notes.create!(notebook: @notebook, title: "Not a scrap", note_type: "md", last_viewed_at: Time.current)

    assert_equal [ recent, old, never ], @user.notes.scrap_targets.to_a
  end
end
