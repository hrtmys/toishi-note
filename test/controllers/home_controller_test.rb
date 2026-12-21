require "test_helper"

class HomeControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "should get index" do
    get root_url
    assert_response :success
  end

  test "should get index with no notebooks at all" do
    Notebook.destroy_all
    get root_url
    assert_response :success
  end

  test "defaults to the first notebook when no notebook_id is given" do
    notebook = users(:one).notebooks.create!(name: "First Notebook")
    get root_url
    assert_response :success
    assert_select "a#sidebarMenuLabel", text: /Toishi Note/
  end

  test "selects the requested notebook, folder and note via params" do
    notebook = users(:one).notebooks.create!(name: "Chosen Notebook")
    folder = notebook.folders.create!(name: "Chosen Folder")
    note = folder.notes.create!(notebook: notebook, title: "Chosen Note", note_type: "md")

    get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: note.id)

    assert_response :success
    assert_select "input[value=?]", note.title
  end

  test "a note page opts out of Turbo's snapshot cache, and a page without a note keeps it" do
    notebook = users(:one).notebooks.create!(name: "Cache Notebook")
    folder = notebook.folders.create!(name: "Cache Folder")
    note = folder.notes.create!(notebook: notebook, title: "Cached?", note_type: "md")

    get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: note.id)
    assert_select 'head meta[name="turbo-cache-control"][content="no-cache"]', count: 1

    Notebook.destroy_all
    get root_url
    assert_response :success
    assert_select 'meta[name="turbo-cache-control"]', count: 0
  end

  test "orders notes with pinned ones first, then newest-updated" do
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")
    older = folder.notes.create!(notebook: notebook, title: "Older", note_type: "md", updated_at: 2.days.ago)
    newer = folder.notes.create!(notebook: notebook, title: "Newer", note_type: "md", updated_at: 1.day.ago)
    pinned_but_oldest = folder.notes.create!(notebook: notebook, title: "Pinned", note_type: "md", updated_at: 3.days.ago, is_pinned: true)

    get root_url(notebook_id: notebook.id, folder_id: folder.id)

    assert_response :success
    positions = [ pinned_but_oldest, newer, older ].map { |note| response.body.index(note.title) }
    assert_equal positions.sort, positions
  end

  test "opening a note records last_viewed_at without touching updated_at" do
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")
    note = folder.notes.create!(notebook: notebook, title: "Note", note_type: "md")
    original_updated_at = note.updated_at

    travel_to 1.hour.from_now do
      get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: note.id)
    end

    note.reload
    assert_in_delta 1.hour.from_now.to_i, note.last_viewed_at.to_i, 5
    # Viewing is not editing — see PaletteController's own comment on why
    # this must stay update_column, never #touch or #update.
    assert_equal original_updated_at.to_i, note.updated_at.to_i
  end

  test "not opening a specific note leaves last_viewed_at on every note untouched" do
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")
    note = folder.notes.create!(notebook: notebook, title: "Note", note_type: "md")

    get root_url(notebook_id: notebook.id, folder_id: folder.id)

    assert_nil note.reload.last_viewed_at
  end

  test "visiting a notebook and folder remembers them as the user's last position" do
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")

    get root_url(notebook_id: notebook.id, folder_id: folder.id)

    users(:one).reload
    assert_equal notebook.id, users(:one).last_notebook_id
    assert_equal folder.id, users(:one).last_folder_id
  end

  test "a later visit with no params falls back to the remembered notebook and folder" do
    users(:one).notebooks.create!(name: "First Notebook")
    remembered_notebook = users(:one).notebooks.create!(name: "Remembered Notebook")
    remembered_folder = remembered_notebook.folders.create!(name: "Remembered Folder")
    users(:one).update_columns(last_notebook_id: remembered_notebook.id, last_folder_id: remembered_folder.id)

    get root_url

    assert_response :success
    assert_select "li.bg-secondary", text: /#{Regexp.escape(remembered_folder.name)}/
  end

  test "a remembered folder belonging to a different notebook is ignored" do
    notebook = users(:one).notebooks.create!(name: "Notebook")
    other_notebook = users(:one).notebooks.create!(name: "Other Notebook")
    other_folder = other_notebook.folders.create!(name: "Other Folder")
    own_folder = notebook.folders.create!(name: "Own Folder")
    users(:one).update_columns(last_notebook_id: notebook.id, last_folder_id: other_folder.id)

    get root_url(notebook_id: notebook.id)

    assert_response :success
    users(:one).reload
    assert_equal own_folder.id, users(:one).last_folder_id
  end

  # The sidebar's per-folder rename/delete forms call folder.notebook for
  # their URLs. Without includes(:notebook) on @folders, that's one query
  # per folder row (an N+1). Count queries against the notebooks table
  # directly, so the assertion holds regardless of how many folders exist.
  test "rendering the sidebar does not issue one notebooks query per folder (no N+1)" do
    notebook = users(:one).notebooks.create!(name: "Notebook")
    3.times { |i| notebook.folders.create!(name: "Folder #{i}") }

    notebook_preload_queries = 0
    callback = lambda do |_name, _start, _finish, _id, payload|
      sql = payload[:sql]
      # Matches specifically the plain "look this notebook up by id" query
      # that folder.notebook's association loader (or its preload) issues —
      # not any query that merely joins through notebooks for unrelated
      # Current.user-scoping (@notebooks, @current_note, @palette_notes,
      # etc. all do that and would otherwise inflate this count with
      # queries this test isn't about).
      notebook_preload_queries += 1 if sql.match?(/FROM "notebooks" WHERE "notebooks"\."id"/) && !payload[:cached]
    end

    # Rails' per-request query cache would otherwise cache repeat identical
    # SELECT ... WHERE id = ? calls (same notebook, same bind value) and
    # mask an N+1 that would still cost real queries whenever folders
    # belong to different notebooks. Disable it so the count reflects
    # actual per-call queries, not what happens to get deduped this run.
    ActiveRecord::Base.uncached do
      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
        get root_url(notebook_id: notebook.id)
      end
    end

    assert_response :success
    # One preload query for the notebooks association, not one per folder —
    # with 3 folders (all sharing this one notebook), an N+1 would issue 3.
    assert_operator notebook_preload_queries, :<=, 1,
      "expected @folders to be eager-loaded with :notebook (<= 1 such query), got #{notebook_preload_queries}"
  end

  test "the editor export link and the sidebar notebook export icon point at the export endpoints" do
    # Absorbs ExportTest's two href system tests: an href is static markup,
    # fully covered by assert_select without a browser.
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")
    note = folder.notes.create!(notebook: notebook, title: "Note", note_type: "md")

    get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: note.id)

    assert_response :success
    assert_select "a[href=?]", export_note_path(note), text: I18n.t("home.common.export")
    assert_select "#notebooks-list a[title=?][href=?]", I18n.t("home.notebooks.export"), export_notebook_path(notebook)
  end

  test "organize renders the full tree instead of the note editor" do
    # Entering Organize is a plain logo link, so a GET plus static
    # assertions covers it with no browser.
    notebook = users(:one).notebooks.create!(name: "Organize Notebook")
    folder = notebook.folders.create!(name: "Organize Folder")
    note = folder.notes.create!(notebook: notebook, title: "Organize Note", note_type: "md")

    get root_url(organize: true, notebook_id: notebook.id, folder_id: folder.id, note_id: note.id)

    assert_response :success
    assert_select "h2", text: I18n.t("home.organize.heading")
    assert_select "#organize-notebooks-tree", text: /Organize Notebook/
    assert_select "#organize-notebooks-tree", text: /Organize Folder/
    assert_select "#organize-notebooks-tree", text: /Organize Note/
    assert_select "textarea[name='note[content]']", count: 0
  end

  test "organize back link returns to exactly the note that was open" do
    notebook = users(:one).notebooks.create!(name: "Organize Notebook")
    folder = notebook.folders.create!(name: "Organize Folder")
    note = folder.notes.create!(notebook: notebook, title: "Organize Note", note_type: "md")

    get root_url(organize: true, notebook_id: notebook.id, folder_id: folder.id, note_id: note.id)

    assert_response :success
    assert_select "a[href=?]", root_path(notebook_id: notebook.id, folder_id: folder.id, note_id: note.id),
      text: I18n.t("home.organize.back")
  end

  test "organize with a note_id that no longer exists still renders, and backs out cleanly" do
    notebook = users(:one).notebooks.create!(name: "Organize Notebook")
    folder = notebook.folders.create!(name: "Organize Folder")

    get root_url(organize: true, notebook_id: notebook.id, folder_id: folder.id, note_id: 999_999)

    assert_response :success
    assert_select "h2", text: I18n.t("home.organize.heading")
    assert_select "a[href=?]", root_path(notebook_id: notebook.id, folder_id: folder.id),
      text: I18n.t("home.organize.back")
  end

  test "the layout links the manifest with use-credentials, so Cloudflare Access cookies reach it" do
    get root_url

    assert_response :success
    assert_select "link[rel=manifest][href='/manifest.json'][crossorigin='use-credentials']"
  end

  test "the sidebar and md editor toolbar render in the signed-in user's locale" do
    # Locale-driven copy is server-rendered — assert_select covers it.
    # Only the Language-switch flow and the Stimulus toast need a browser.
    users(:one).update!(locale: "ja")
    notebook = users(:one).notebooks.create!(name: "Test Notebook")
    folder = notebook.folders.create!(name: "Test Folder")
    note = folder.notes.create!(notebook: notebook, title: "Note", content: "Hello", note_type: "md")

    get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: note.id)

    assert_response :success
    assert_select "html[lang=ja]"
    assert_select "button[title=?]", I18n.t("home.header.settings", locale: :ja)
    assert_select "#settingsModal[aria-labelledby=settingsModalLabel] #settingsModalLabel", text: I18n.t("settings.title", locale: :ja)
    assert_select "#settingsModal .btn-close[aria-label=?]", I18n.t("home.common.close", locale: :ja)
    assert_select "*", text: I18n.t("home.notebooks.heading", locale: :ja)
    assert_select "*", text: I18n.t("home.folders.heading", locale: :ja)
    assert_select "*", text: I18n.t("home.files.heading", locale: :ja)
    assert_select "button[title=?]", I18n.t("editor.modes.edit_only", locale: :ja)
    assert_select "textarea[placeholder=?]", I18n.t("editor.content_placeholder", locale: :ja)
    assert_select "button[title=?]", I18n.t("editor.fab.button_title", locale: :ja)
  end

  test "the pinned section lists a pinned note from a notebook other than the open one" do
    open_notebook = users(:one).notebooks.create!(name: "Open Notebook")
    open_folder = open_notebook.folders.create!(name: "Open Folder")
    other_notebook = users(:one).notebooks.create!(name: "Other Notebook")
    other_folder = other_notebook.folders.create!(name: "Other Folder")
    pinned = other_folder.notes.create!(notebook: other_notebook, title: "Far Away Pinned", note_type: "md", is_pinned: true)

    get root_url(notebook_id: open_notebook.id, folder_id: open_folder.id)

    assert_response :success
    assert_select "#pinned-list", text: /#{Regexp.escape(pinned.title)}/
  end

  test "the pinned section never shows another user's pinned notes" do
    own_notebook = users(:one).notebooks.create!(name: "Own Notebook")
    own_folder = own_notebook.folders.create!(name: "Own Folder")
    own_folder.notes.create!(notebook: own_notebook, title: "Own Pinned", note_type: "md", is_pinned: true)
    foreign_notebook = users(:two).notebooks.create!(name: "Foreign Notebook")
    foreign_folder = foreign_notebook.folders.create!(name: "Foreign Folder")
    foreign_folder.notes.create!(notebook: foreign_notebook, title: "Foreign Pinned", note_type: "md", is_pinned: true)

    get root_url(notebook_id: own_notebook.id, folder_id: own_folder.id)

    assert_response :success
    assert_select "#pinned-list", text: /Own Pinned/
    assert_no_match(/Foreign Pinned/, response.body)
  end

  test "with no pinned notes the pinned section renders nothing at all" do
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")
    folder.notes.create!(notebook: notebook, title: "Plain Note", note_type: "md")

    get root_url(notebook_id: notebook.id, folder_id: folder.id)

    assert_response :success
    assert_select "#pinned-list", count: 0
  end

  test "the palette's blank-query list preselects the note viewed just before the open one, as a listbox" do
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")
    first = folder.notes.create!(notebook: notebook, title: "First Viewed", note_type: "md")
    second = folder.notes.create!(notebook: notebook, title: "Second Viewed", note_type: "md")

    travel_to(2.minutes.ago) { get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: first.id) }
    get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: second.id)

    assert_response :success
    assert_select "ul#palette-listbox[role=listbox]" do
      assert_select "li[role=option]", minimum: 2
      assert_select "li[role=option][aria-selected=true]", count: 1
      assert_select "li[role=option][aria-selected=true]", text: /First Viewed/
      assert_select "li[role=option][aria-selected=false]", text: /Second Viewed/
    end
  end

  test "the palette's blank-query list with a single note selects that note" do
    users(:one).notes.each(&:destroy!)
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")
    only = folder.notes.create!(notebook: notebook, title: "Only Note", note_type: "md")

    get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: only.id)

    assert_response :success
    assert_select "ul#palette-listbox li[role=option]", count: 1
    assert_select "ul#palette-listbox li[role=option][aria-selected=true]", text: /Only Note/
  end

  test "a folder with no notes shows the Files empty state" do
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Empty Folder")

    get root_url(notebook_id: notebook.id, folder_id: folder.id)

    assert_response :success
    assert_select "#notes-list", text: I18n.t("home.files.empty")
  end

  test "a notebook with no folders shows the folders empty state and the no-folder prompt" do
    notebook = users(:one).notebooks.create!(name: "Bare Notebook")

    get root_url(notebook_id: notebook.id)

    assert_response :success
    assert_select "#folders-list", text: I18n.t("home.folders.empty")
    assert_select "p", text: I18n.t("home.files.no_folder_selected")
  end

  test "a user with no notebooks gets guidance in the folders pane, in their locale" do
    users(:one).notebooks.destroy_all

    get root_url
    assert_response :success
    assert_select "#folders-list", text: I18n.t("home.folders.no_notebook_selected", locale: :en)

    users(:one).update!(locale: "ja")
    get root_url
    assert_response :success
    assert_select "#folders-list", text: I18n.t("home.folders.no_notebook_selected", locale: :ja)
  end

  test "a pinned note from another notebook links to its own notebook, folder and note" do
    open_notebook = users(:one).notebooks.create!(name: "Open Notebook")
    open_folder = open_notebook.folders.create!(name: "Open Folder")
    other_notebook = users(:one).notebooks.create!(name: "Other Notebook")
    other_folder = other_notebook.folders.create!(name: "Other Folder")
    pinned = other_folder.notes.create!(notebook: other_notebook, title: "Far Pinned", note_type: "md", is_pinned: true)
    notes(:two).update!(title: "議事録 他人", title_customized: true, is_pinned: true)
    href = root_path(notebook_id: other_notebook.id, folder_id: other_folder.id, note_id: pinned.id)

    get root_url(notebook_id: open_notebook.id, folder_id: open_folder.id)
    assert_response :success
    assert_select "#pinned-list a[href=?]", href
    assert_no_match "議事録 他人", css_select("#pinned-list").text

    get href
    assert_response :success
    assert_select "input[value=?]", "Far Pinned"
  end

  test "the editor FAB and its sections render only for enabled features" do
    sections = { editor_fab_enabled: "ai-formatting", compare_enabled: "compare", table_paste_enabled: "table-paste" }
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")
    note = folder.notes.create!(notebook: notebook, title: "Note", note_type: "md")
    open_note = -> { get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: note.id) }

    users(:one).update!(sections.keys.index_with(false))
    open_note.call
    assert_select "[data-editor-fab].d-none", count: 1

    sections.each do |flag, section|
      users(:one).update!(sections.keys.index_with(false).merge(flag => true))
      open_note.call
      assert_select "[data-editor-fab]:not(.d-none)", count: 1
      assert_select "[data-editor-fab] button[data-editor-fab-target=button]"
      sections.each_value do |other|
        selector = "[data-editor-fab-section=?]:not(.d-none)"
        assert_select selector, other, count: other == section ? 1 : 0
      end
    end

    users(:one).update!(sections.keys.index_with(true))
    open_note.call
    assert_select "[data-editor-fab-section]:not(.d-none)", count: 3
  end

  test "the FAB never renders on todo or scrap notes" do
    users(:one).update!(editor_fab_enabled: true, compare_enabled: true, table_paste_enabled: true)
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")

    %w[todo scrap].each do |type|
      note = folder.notes.create!(notebook: notebook, title: "#{type} note", note_type: type)
      get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: note.id)
      assert_response :success
      assert_select "[data-editor-fab]", count: 0
    end
  end

  test "Quick Formatting offers exactly the five transforms, wired to their keys" do
    users(:one).update!(editor_fab_enabled: true)
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")
    note = folder.notes.create!(notebook: notebook, title: "Note", note_type: "md")

    get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: note.id)

    assert_response :success
    assert_select "[data-text-format-target=option]", count: 5
    {
      "fmtFullwidth" => "fullwidth_to_halfwidth",
      "fmtPunct" => "punctuation_space",
      "fmtNumJp" => "number_jp_space",
      "fmtNewlines" => "collapse_newlines",
      "fmtBrackets" => "remove_brackets"
    }.each do |id, value|
      assert_select "input##{id}[type=checkbox][value=?][data-text-format-target=option]", value
      assert_select "label[for=?]", id, text: I18n.t("editor.fab.format.#{value}")
    end
  end

  test "add-form fields and the note title carry accessible labels, in the user's locale" do
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")
    todo = folder.notes.create!(notebook: notebook, title: "Todo", note_type: "todo")
    scrap = folder.notes.create!(notebook: notebook, title: "Scrap", note_type: "scrap")

    get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: todo.id)
    assert_response :success
    assert_select "input[type=text][aria-label=?]", I18n.t("home.todo.content_placeholder")
    assert_select "input[type=date][aria-label=?]", I18n.t("home.todo.due_date_label")
    assert_select "#note_title_input[aria-label=?]", I18n.t("notes.title_placeholder")

    get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: scrap.id)
    assert_response :success
    assert_select "textarea[aria-label=?]", I18n.t("home.scrap.content_placeholder")

    users(:one).update!(locale: "ja")
    get root_url(notebook_id: notebook.id, folder_id: folder.id, note_id: todo.id)
    assert_response :success
    assert_select "input[type=date][aria-label=?]", I18n.t("home.todo.due_date_label", locale: :ja)
    assert_select "#note_title_input[aria-label=?]", I18n.t("notes.title_placeholder", locale: :ja)
  end

  test "sidebar icon-only buttons carry accessible names, in the user's locale" do
    notebook = users(:one).notebooks.create!(name: "Notebook")
    folder = notebook.folders.create!(name: "Folder")
    labels = %w[home.notebooks.new home.folders.new home.files.new_md home.files.new_todo home.files.new_scrap
                home.sort.updated home.sort.created home.sort.title]

    %w[en ja].each do |locale|
      users(:one).update!(locale: locale)
      get root_url(notebook_id: notebook.id, folder_id: folder.id)
      assert_response :success
      labels.each { |key| assert_select "#sidebarMenu button[aria-label=?]", I18n.t(key, locale: locale) }
    end
  end

  test "the Settings modal renders in Japanese for a ja user, except the Language label" do
    users(:one).update!(locale: "ja")

    get root_url

    assert_response :success
    assert_select "#settingsModal" do
      assert_select "button[role=tab]", text: I18n.t("settings.tabs.account", locale: :ja)
      assert_select "button[role=tab]", text: "Language"
      assert_select "button", text: I18n.t("home.sign_out", locale: :ja)
      assert_select "input#localeJa[checked]"
    end
  end

  # Two nested editor controllers left the outer one without targets, so it
  # failed to connect ("Missing target element editBtn") on every md note.
  test "an md note page has exactly one editor controller, holding its mode buttons" do
    note = notes(:one)
    get root_url(notebook_id: note.notebook_id, folder_id: note.folder_id, note_id: note.id)

    assert_select "[data-controller~='editor']", count: 1
    assert_select "[data-controller~='editor'] [data-editor-target='editBtn']", count: 1
  end
end
