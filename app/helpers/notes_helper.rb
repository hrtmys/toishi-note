module NotesHelper
  NOTE_TYPE_ICONS = {
    "md" => "bi-filetype-md",
    "todo" => "bi-check2-square",
    "scrap" => "bi-pin-angle",
    "temp" => "bi-clock-history"
  }.freeze
  DEFAULT_NOTE_ICON = "bi-file-earmark-text"
  # A browser-only temporary note: the tab it lives in, next to the timed one's clock.
  LOCAL_TEMP_NOTE_ICON = "bi-window"
  # A form that creates or moves a note goes out once (submit_once_controller.js).
  SUBMIT_ONCE_ACTIONS = "submit->submit-once#guard:capture turbo:submit-start->submit-once#started turbo:submit-end->submit-once#ended".freeze

  def note_icon_class(note)
    NOTE_TYPE_ICONS.fetch(note.note_type, DEFAULT_NOTE_ICON)
  end

  # Keeps a fresh one-week note reading 7 days, not 6, despite rounding down.
  REMAINING_GRACE = 5.minutes

  # How long a timed temporary note has left: "6d" in lists, "Vanishes in 6 days"
  # (length: :long) in the editor. Rounded down, so it never looks safer than it is.
  def temporary_note_remaining(note, length: :short)
    seconds = [ note.expires_at - Time.current, 0 ].max
    padded = seconds + REMAINING_GRACE
    unit, count =
      if padded >= 1.day then [ "days", (padded / 1.day).floor ]
      elsif padded >= 1.hour then [ "hours", (padded / 1.hour).floor ]
      else [ "minutes", [ (seconds / 1.minute).ceil, 1 ].max ]
      end
    t("temporary_notes.remaining.#{length}.#{unit}", count: count)
  end
end
