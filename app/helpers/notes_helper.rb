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

  # How long a timed temporary note has left: "6d" in lists (length:
  # :short), "Vanishes in 6 days" in the editor (length: :long). Rounded
  # to the nearest unit, so a fresh one-week note reads 7 days, not 6.
  def temporary_note_remaining(note, length: :short)
    seconds = [ note.expires_at - Time.current, 0 ].max
    minutes = [ (seconds / 1.minute).ceil, 1 ].max
    hours = (seconds / 1.hour).round
    unit, count =
      if hours >= 24 then [ "days", (seconds / 1.day).round ]
      elsif minutes >= 60 then [ "hours", hours ]
      else [ "minutes", minutes ]
      end
    t("temporary_notes.remaining.#{length}.#{unit}", count: count)
  end
end
