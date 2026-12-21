class Note < ApplicationRecord
  include Exportable

  belongs_to :notebook
  belongs_to :folder

  has_many :todo_items, -> { order(:position) }, dependent: :destroy
  has_many :scrap_items, -> { order(:position) }, dependent: :destroy
  has_many_attached :images

  # String-backed (not the default integer) so values already stored in
  # the column keep meaning without a data migration; just adds Note.md,
  # note.md?, etc. Old "txt" fallback was folded into "md" by migration.
  enum :note_type, { md: "md", todo: "todo", scrap: "scrap", temp: "temp" }, default: "md"

  # A temporary note's time limit choices, keyed by what expiry_duration
  # stores. A duration counts from the last content edit; "custom" is a
  # fixed time that doesn't move (docs/product/temporary-note.md §4).
  EXPIRY_DURATIONS = { "1d" => 1.day, "1w" => 1.week, "1m" => 1.month }.freeze
  DEFAULT_EXPIRY = "1w"
  CUSTOM_EXPIRY = "custom"
  # A browser-only temporary note's client-side id (lib/local_temporary_notes.js):
  # the server only ever sees it to hand one back after it took the content.
  LOCAL_ID_FORMAT = /\A[0-9a-f]{32}\z/

  validates :title, presence: true
  # The enum's default only applies when note_type is genuinely unset —
  # an explicit `note_type: nil` sails past it and the enum's own
  # ArgumentError guard, so this catches it with a normal validation error.
  validates :note_type, presence: true
  validates :expiry_duration, inclusion: { in: EXPIRY_DURATIONS.keys }, allow_nil: true
  validates :expires_at, presence: true, if: :temp?
  validate :expires_at_in_future, if: -> { temp? && will_save_change_to_expires_at? }

  # Every note query goes through User/Notebook/Folder#notes, which apply
  # this, so an expired temporary note vanishes from every read path at once.
  scope :live, -> { where(arel_table[:note_type].not_eq("temp").or(arel_table[:expires_at].gt(Time.current))) }
  # What the weekly sweep deletes; never shown, only waiting for deletion.
  scope :expired, -> { temp.where(expires_at: ..Time.current) }
  # The sidebar's "Temporary notes" section: soonest to vanish first.
  scope :temporary_by_expiry, -> { temp.includes(:notebook, :folder).reorder(:expires_at) }
  # Send to Scrap's picker: most recently viewed first, never-viewed last.
  scope :scrap_targets, -> { scrap.includes(:notebook, :folder).reorder(Arel.sql("notes.last_viewed_at IS NULL, notes.last_viewed_at DESC, notes.id DESC")) }

  # The palette's and the home page's shared "resting state": the 10 most
  # recently viewed notes, most recent first. reorder (not order) is
  # needed because notebooks already declares a default order scope that
  # a plain #order would only append to.
  scope :recently_viewed, -> { includes(:notebook, :folder).reorder(last_viewed_at: :desc).limit(10) }
  scope :pinned, -> { where(is_pinned: true).includes(:notebook, :folder).reorder(:title) }

  before_validation :auto_set_title
  before_validation :slide_expiry

  def self.default_title_for(note_type)
    I18n.t("notes.default_title.#{note_type}", default: I18n.t("notes.default_title.md"))
  end

  # Ranks +scope+ (an already Current.user-scoped relation) against a
  # search +query+ for the command palette: exact-prefix title matches
  # first, then everything else, each group most-recently-viewed first.
  # A blank query falls back to the palette's normal resting state — the
  # 10 most recently viewed notes.
  def self.search_ranked(scope, query)
    return scope.recently_viewed if query.blank?

    like = "%#{sanitize_sql_like(query)}%"
    # Capped at 50 candidates before the Ruby-side sort — this app's
    # audience is too small for that to matter, and it keeps the
    # exact-prefix-first ranking simple without raw SQL.
    candidates = scope.where("title LIKE ? ESCAPE '\\'", like).limit(50).to_a

    prefix_matches, other_matches = candidates.partition { |note| note.title.downcase.start_with?(query.downcase) }
    by_recency = ->(note) { note.last_viewed_at || Time.at(0) }

    (prefix_matches.sort_by(&by_recency).reverse + other_matches.sort_by(&by_recency).reverse).first(10)
  end

  # Shared "brand new note living in this folder" factory — both a fresh
  # note (NotesController#create, empty content) and a promoted scrap
  # (ScrapItemsController#promote, content: the scrap's own content) need
  # the exact same title/note_type/notebook wiring, just different
  # note_type/content inputs.
  def self.create_in_folder!(folder:, notebook:, note_type:, content:, title: nil, expiry: nil, expires_at: nil)
    note = folder.notes.new(
      notebook: notebook,
      title: title.presence || default_title_for(note_type),
      note_type: note_type,
      content: content
    )
    note.assign_expiry(expiry, expires_at) if note.temp?
    note.save!
    note
  end

  # The time-limit modal's choice: an EXPIRY_DURATIONS key, or CUSTOM_EXPIRY
  # with an ISO 8601 +custom_at+. Anything else leaves expires_at blank,
  # which fails validation instead of guessing.
  def assign_expiry(choice, custom_at = nil)
    if EXPIRY_DURATIONS.key?(choice)
      self.expiry_duration = choice
      self.expires_at = EXPIRY_DURATIONS.fetch(choice).from_now
    else
      self.expiry_duration = nil
      self.expires_at = choice == CUSTOM_EXPIRY ? self.class.parse_expiry_time(custom_at) : nil
    end
  end

  def self.parse_expiry_time(value)
    Time.iso8601(value.to_s).in_time_zone
  rescue ArgumentError
    nil
  end

  def expiry_choice
    expiry_duration || CUSTOM_EXPIRY
  end

  # Turns a temporary note into an ordinary Markdown note in place: same
  # folder, same title, no time limit.
  def save_as_markdown!
    update!(note_type: "md", expires_at: nil, expiry_duration: nil)
  end

  # Send to Scrap: the content's image links keep working once this note is
  # destroyed, because its images now belong to +other+ instead of being purged.
  def hand_images_to!(other)
    ActiveStorage::Attachment.where(record_type: self.class.name, record_id: id, name: "images").update_all(record_id: other.id)
    association(:images_attachments).reset
    association(:images_blobs).reset
  end

  def todo_items_total_count
    todo_items_counts_by_checked.values.sum
  end

  def todo_items_completed_count
    todo_items_counts_by_checked[true] || 0
  end

  def todo_completion_percentage
    total = todo_items_total_count
    return 0 if total.zero?

    (todo_items_completed_count.to_f / total * 100).round
  end

  # The loaded_* helpers read the preloaded todo_items association in Ruby
  # instead of querying, so they are only correct when the caller used
  # .includes(:todo_items) — the Todos hub's project view does.
  def loaded_todo_progress
    "#{todo_items.count(&:is_checked?)}/#{todo_items.size}"
  end

  def loaded_overdue_count
    todo_items.count(&:overdue?)
  end

  # A note with no due dates anywhere is annotated as a plain checklist.
  def loaded_checklist?
    todo_items.none?(&:due_date)
  end

  def loaded_open_todo_items
    todo_items.reject(&:is_checked?).sort_by { |item| [ item.due_date ? 0 : 1, item.due_date ] }
  end

  # Dispatches on the first non-blank char: "[" or "{" is JSON, anything
  # else is "- [ ]" Markdown via TodoPaste. Kept separate from
  # #build_bulk_todo_items so a caller can cap the entry count first.
  def self.parse_bulk_todo_entries(raw_json)
    text = raw_json.to_s
    return parse_bulk_todo_markdown(text) unless text.lstrip.start_with?("[", "{")

    parsed = JSON.parse(text)
    parsed.is_a?(Array) ? parsed : []
  rescue JSON::ParserError
    []
  end

  # A removal marker has nothing to append to here — this path only ever
  # creates items — so such a line is dropped rather than built.
  def self.parse_bulk_todo_markdown(text)
    TodoPaste.parse(text, lenient: true).lines.reject(&:delete?).map do |line|
      { "content" => line.content, "checked" => line.checked, "due_date" => line.due.is_a?(Date) ? line.due : nil }
    end
  end

  # Builds (but does not save) a TodoItem on this note for each valid entry
  # in +entries+ (as returned by .parse_bulk_todo_entries), silently
  # skipping malformed or blank ones. The caller decides how to persist
  # the result — see TodoItemsController#bulk_create.
  def build_bulk_todo_items(entries)
    entries.filter_map { |entry| build_bulk_todo_item(entry) }
  end

  # Converts this note to its exported Markdown form. TODO/Scrap are
  # structured data with fixed conversion rules — md notes are already
  # Markdown, so they pass through unchanged.
  def to_markdown
    case note_type
    when "todo"
      todo_items.map { |item| todo_item_markdown_line(item) }.join("\n")
    when "scrap"
      scrap_items.map(&:content).join("\n\n---\n\n")
    else
      content.to_s
    end
  end

  def export_filename
    "#{export_basename}.md"
  end

  # Attaches a pasted/dropped image, auto-converting to WebP unless the
  # uploader opted out (Settings > Editor). Returns the attached blob.
  def attach_uploaded_image(uploaded_file, compress:)
    if compress
      converted = ImageProcessing::Vips.source(uploaded_file.to_io).convert("webp").call
      basename = File.basename(uploaded_file.original_filename.to_s, ".*").presence || "image"
      images.attach(io: converted, filename: "#{basename}.webp", content_type: "image/webp")
    else
      images.attach(io: uploaded_file.to_io, filename: uploaded_file.original_filename, content_type: uploaded_file.content_type)
    end

    images.last
  end

  # Shared with TodoHandoff (the /todos.md generator) so the checkbox/due
  # format has exactly one implementation. Do not change what this returns —
  # Note/Notebook export pin it byte for byte.
  def todo_item_markdown_line(item)
    checkbox = item.is_checked? ? "[x]" : "[ ]"
    due = item.due_date ? " (due: #{item.due_date.iso8601})" : ""
    "- #{checkbox} #{item.content}#{due}"
  end

  private

  # Single grouped-COUNT query, memoized per note instance, so a render
  # that asks for both the total and the completed count (e.g. the
  # todo-progress partial) issues one query instead of two or three.
  def todo_items_counts_by_checked
    @todo_items_counts_by_checked ||= todo_items.group(:is_checked).count
  end

  def export_display_name
    title
  end

  def build_bulk_todo_item(entry)
    content, checked, due_date =
      case entry
      when String
        [ entry, false, nil ]
      when Hash
        [ entry["content"], entry.values_at("checked", "is_checked", "done").compact.first, entry["due_date"] ]
      end

    return unless content.is_a?(String) && content.strip.present?

    todo_items.build(content: content.strip, is_checked: !!checked, due_date: due_date)
  end

  def auto_set_title
    # Clearing the title hands control back to auto-titling, so a blanked
    # title re-derives from content (or the placeholder) on this and later
    # saves instead of staying locked as customized.
    self.title_customized = false if title.blank?

    # title_customized replaces an old placeholder-text comparison that
    # misfired on a locale switch. Gated to !persisted? so a later save
    # never re-runs this against the current locale's placeholder.
    if !persisted? && !title_customized? && title.present? && title != self.class.default_title_for(note_type)
      self.title_customized = true
    end

    if !title_customized? && content.present? && (md? || temp?)
      first_line = content.lines.reject(&:blank?).first
      self.title = first_line.strip.truncate(30) if first_line
    end

    # Fall back to the placeholder title if it's still blank after the above.
    self.title = self.class.default_title_for(note_type) if title.blank?
  end

  # A duration counts from the last content edit; reads and title-only
  # saves never move it, and a fixed custom time never moves at all.
  def slide_expiry
    return unless temp? && EXPIRY_DURATIONS.key?(expiry_duration)
    return unless new_record? || will_save_change_to_content?

    self.expires_at = EXPIRY_DURATIONS.fetch(expiry_duration).from_now
  end

  def expires_at_in_future
    errors.add(:expires_at, :invalid) if expires_at.present? && expires_at <= Time.current
  end
end
