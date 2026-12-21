require "test_helper"

# The remaining-time label must never make a temporary note look safer than it is.
class NotesHelperTest < ActionView::TestCase
  def label(left)
    note = Note.new(note_type: "temp", expires_at: Time.current + left)
    I18n.with_locale(:en) { temporary_note_remaining(note) }
  end

  test "rounds down, so 36 hours left reads one day, not two" do
    freeze_time do
      assert_equal "1d", label(36.hours)
      assert_equal "1h", label(90.minutes)
    end
  end

  test "a few minutes' grace keeps a fresh note at its full duration" do
    freeze_time do
      assert_equal "7d", label(1.week - 30.seconds)
      assert_equal "1d", label(1.day - 2.minutes)
    end
  end

  test "under an hour counts whole minutes up, and never shows zero" do
    freeze_time do
      assert_equal "23h", label(1.day - 30.minutes)
      assert_equal "50m", label(50.minutes - 30.seconds)
      assert_equal "1m", label(5.seconds)
      assert_equal "1m", label(-1.minute)
    end
  end
end
