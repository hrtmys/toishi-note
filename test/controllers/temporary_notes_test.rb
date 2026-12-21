require "test_helper"

# Temporary notes in "Keep until…" mode (docs/product/temporary-note.md §4):
# creation and the ways out, plus one test per read/write path proving an
# expired note is gone from it at once.
class TemporaryNotesTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @notebook = users(:one).notebooks.create!(name: "Drafts")
    @folder = @notebook.folders.create!(name: "Prompts")
    @note = create_temp("Live draft", content: "Live body")
    @expired = create_temp("Expired draft", content: "Expired body")
    @expired.update_columns(expires_at: 1.minute.ago, is_pinned: true, last_viewed_at: Time.current)
  end

  def create_temp(title, content: "", expiry: "1w", folder: @folder)
    note = folder.notes.new(notebook: folder.notebook, title: title, title_customized: true, note_type: "temp", content: content)
    note.assign_expiry(expiry)
    note.save!
    note
  end

  def home(note: nil)
    get root_url(notebook_id: @notebook.id, folder_id: @folder.id, note_id: note&.id)
  end

  # --- Creating -------------------------------------------------------------

  test "the files pane has a New temporary note button that opens the modal instead of posting" do
    home

    assert_select "button[data-action='offcanvas#openModal'][data-offcanvas-modal-param='temporaryNoteModal'][aria-label=?]", I18n.t("home.files.new_temp") do
      assert_select "i.bi-clock-history"
    end
    assert_select "#temporaryNoteModal form[action=?][method=post]", notes_path do
      assert_select "input[type=hidden][name=folder_id][value=?]", @folder.id.to_s
      assert_select "input[type=hidden][name=note_type][value=temp]"
      assert_select "input[name=mode][value=server][checked]"
      assert_select "input[name=mode][value=local]:not([checked])"
      assert_select "input[name=expiry][value='1w'][checked]"
      assert_select "input[name=expiry]", 4
      assert_select "button[type=submit]", text: I18n.t("temporary_notes.modal.create")
    end
  end

  test "the modal's copy never calls a browser-only note secure or private" do
    home
    modal_text = css_select("#temporaryNoteModal").text

    assert_no_match(/secure|private/i, modal_text)
    assert_includes modal_text, I18n.t("temporary_notes.modal.backup_note")
  end

  test "creating with nothing changed makes a one-week note and opens it" do
    freeze_time do
      assert_difference("Note.count") { post notes_url, params: { folder_id: @folder.id, note_type: "temp" } }

      note = Note.last
      assert note.temp?
      assert_equal 1.week.from_now, note.expires_at
      assert_redirected_to root_path(notebook_id: @notebook.id, folder_id: @folder.id, note_id: note.id)
    end
  end

  test "creating with a duration or a custom time stores it" do
    post notes_url, params: { folder_id: @folder.id, note_type: "temp", mode: "server", expiry: "1d" }
    assert_equal "1d", Note.last.expiry_duration

    post notes_url, params: { folder_id: @folder.id, note_type: "temp", expiry: "custom", expires_at: "2030-05-06T07:08:00+09:00" }
    assert_nil Note.last.expiry_duration
    assert_equal Time.utc(2030, 5, 5, 22, 8), Note.last.expires_at
  end

  test "a custom time in the past creates nothing and says why" do
    assert_no_difference("Note.count") do
      post notes_url, params: { folder_id: @folder.id, note_type: "temp", expiry: "custom", expires_at: 1.hour.ago.iso8601 }
    end
    assert_redirected_to root_path(notebook_id: @notebook.id, folder_id: @folder.id)
    assert_equal I18n.t("temporary_notes.flash.invalid_expiry"), flash[:toast]
  end

  test "creating in another user's folder is refused" do
    other_folder = folders(:two)

    assert_no_difference("Note.count") do
      post notes_url, params: { folder_id: other_folder.id, note_type: "temp" }
    end
    assert_response :not_found
  end

  # --- Showing a live one ---------------------------------------------------

  test "a live temporary note opens in the Markdown editor with its time limit and ways out" do
    home(note: @note)

    assert_select "[data-controller~='temporary-note'] [data-controller~='editor']"
    assert_select "textarea[name='note[content]']", text: "Live body"
    assert_select "button[data-bs-target='#temporaryNoteSettingsModal'] .note-#{@note.id}-vanishes", text: "Vanishes in 7 days"
    assert_select "button[data-action='click->temporary-note#copy']"
    assert_select "form[action=?]", save_as_markdown_note_path(@note)
    assert_select "#temporaryNoteSettingsModal form[action=?]", expiry_note_path(@note) do
      assert_select "input[name=expiry][value='1w'][checked]"
      assert_select "button[type=submit]", text: I18n.t("temporary_notes.modal.save")
    end
  end

  test "the folder's file list marks temporary notes with a clock and the time left" do
    home

    assert_select "#notes-list li[data-note-type=temp]", 1 do
      assert_select "i.bi-clock-history"
      assert_select ".note-#{@note.id}-remaining", text: "7d"
    end
  end

  test "the sidebar section lists live temporary notes across notebooks, soonest first, with the folder as tooltip" do
    other_notebook = users(:one).notebooks.create!(name: "Elsewhere")
    other_folder = other_notebook.folders.create!(name: "Letters")
    sooner = create_temp("Due tomorrow", expiry: "1d", folder: other_folder)

    home

    assert_select "#temporary-notes-pane:not(.d-none)"
    titles = css_select("#temporary-notes-list li a").map { |a| a.text.strip }
    assert_equal [ "Due tomorrow", "Live draft" ], titles
    assert_select "#temporary-notes-list a[title=?]", "Elsewhere / Letters"
    assert_select "#temporary-notes-list .note-#{sooner.id}-remaining", text: "1d"
  end

  test "the sidebar section is hidden when there are no live temporary notes" do
    @note.destroy!
    home

    assert_select "#temporary-notes-pane.d-none"
    assert_select "#temporary-notes-list li", 0
  end

  test "Send to Scrap's picker lists the user's Scrap notes, most recent first, first preselected" do
    old = @folder.notes.create!(notebook: @notebook, title: "Old scrap", note_type: "scrap", last_viewed_at: 2.days.ago)
    recent = @folder.notes.create!(notebook: @notebook, title: "Recent scrap", note_type: "scrap", last_viewed_at: 1.hour.ago)
    foreign = notes(:two).folder.notes.create!(notebook: notebooks(:two), title: "Foreign scrap", note_type: "scrap")

    home(note: @note)

    assert_select "#sendToScrapModal form[action=?]", send_to_scrap_note_path(@note) do
      values = css_select("input[name=scrap_note_id]").map { |input| input["value"] }
      assert_equal [ recent.id.to_s, old.id.to_s ], values
      assert_select "input[name=scrap_note_id][value=?][checked]", recent.id.to_s
      assert_select "input[name=scrap_note_id][value=?]", foreign.id.to_s, count: 0
    end
  end

  # --- Every path leaves an expired one out ---------------------------------

  test "expired: not in the folder's file list" do
    home
    assert_select "#notes-list", text: /Expired draft/, count: 0
  end

  test "expired: not in the sidebar's temporary notes section" do
    home
    assert_select "#temporary-notes-list", text: /Expired draft/, count: 0
  end

  test "expired: not in the pinned list" do
    home
    assert_select "#pinned-list", count: 0
  end

  test "expired: not in the palette's recently viewed list or its search" do
    home
    assert_select "#palette-listbox", text: /Expired draft/, count: 0

    get palette_url(q: "draft")
    assert_select ".palette-result", text: /Live draft/
    assert_select ".palette-result", text: /Expired draft/, count: 0
  end

  test "expired: opening it by id shows no note" do
    travel 1.minute
    assert_no_changes -> { @expired.reload.last_viewed_at } do
      home(note: @expired)
    end

    assert_select "#note_title_input", count: 0
  end

  test "expired: an autosave is refused with 410, and the content stays as it was" do
    patch note_url(@expired), params: { note: { content: "revived?" } }, as: :turbo_stream

    assert_response :gone
    assert_equal "Expired body", @expired.reload.content
    assert @expired.expires_at.past?
  end

  test "expired: a plain HTML rename redirects with a toast instead" do
    patch note_url(@expired), params: { note: { title: "Renamed" } }

    assert_redirected_to root_path
    assert_equal I18n.t("temporary_notes.flash.expired"), flash[:toast]
    assert_equal "Expired draft", @expired.reload.title
  end

  test "expired: another user's expired note is a plain 404, not a 410" do
    sign_in_as users(:two)
    patch note_url(@expired), params: { note: { content: "x" } }, as: :turbo_stream

    assert_response :not_found
  end

  test "expired: note export is a 404" do
    get export_note_url(@expired)
    assert_response :not_found
  end

  test "expired: notebook export leaves it out" do
    get export_notebook_url(@notebook)

    names = []
    Zip::InputStream.open(StringIO.new(response.body)) do |io|
      while (entry = io.get_next_entry)
        names << entry.name
      end
    end
    assert_includes names, "Prompts/Live draft.md"
    assert_not names.any? { |name| name.include?("Expired") }
  end

  test "expired: moving it is a 404" do
    target = @notebook.folders.create!(name: "Target")
    patch move_note_url(@expired), params: { target_folder_id: target.id }

    assert_response :not_found
    assert_equal @folder.id, @expired.reload.folder_id
  end

  test "expired: deleting it by hand is a 404 (the weekly sweep deletes it)" do
    delete note_url(@expired)
    assert_response :not_found
  end

  test "expired: image uploads to it are a 404" do
    post note_images_url(@expired), params: { image: fixture_file_upload("sample_image.png", "image/png") }
    assert_response :not_found
  end

  test "expired: its scrap and todo item endpoints are a 404" do
    post note_scrap_items_url(@expired), params: { content: "x" }, as: :turbo_stream
    assert_response :not_found

    post note_todo_items_url(@expired), params: { content: "x" }, as: :turbo_stream
    assert_response :not_found
  end

  test "expired: not in the Organize view" do
    get root_url(organize: true, notebook_id: @notebook.id, folder_id: @folder.id)

    assert_select "#organize_note_#{@note.id}"
    assert_select "#organize_note_#{@expired.id}", count: 0
  end

  test "expired: the todos.md handoff can't be scoped to it" do
    users(:one).update!(ai_handoff_enabled: true)
    get "/todos.md", params: { note_id: @expired.id }

    assert_response :not_found
  end

  test "expired: changing its time limit, converting or sending it are all refused" do
    patch expiry_note_url(@expired), params: { expiry: "1m" }
    assert_redirected_to root_path
    assert @expired.reload.expires_at.past?

    post save_as_markdown_note_url(@expired)
    assert @expired.reload.temp?

    scrap = @folder.notes.create!(notebook: @notebook, title: "Scrap", note_type: "scrap")
    assert_no_difference("ScrapItem.count") { post send_to_scrap_note_url(@expired), params: { scrap_note_id: scrap.id } }
  end

  # --- Editing a live one ---------------------------------------------------

  test "a content autosave slides the time limit and updates every remaining-time label" do
    travel 2.days

    patch note_url(@note), params: { note: { content: "edited" } }, as: :turbo_stream

    assert_response :success
    assert_in_delta 1.week.from_now, @note.reload.expires_at, 1.second
    assert_match %(targets=".note-#{@note.id}-remaining"), response.body
    assert_match %(targets=".note-#{@note.id}-vanishes"), response.body
  end

  test "an auto-title change also renames the note in the sidebar's temporary-notes section" do
    @note.update!(title_customized: false)
    home
    assert_select "#temporary-notes-list .note-#{@note.id}-title", text: "Live body"

    patch note_url(@note), params: { note: { content: "<b>Dear teacher</b>\nbody" } }, as: :turbo_stream

    assert_response :success
    stream = Nokogiri::HTML5.fragment(response.body).at_css(%(turbo-stream[action="update"][targets=".note-#{@note.id}-title"] template))
    assert stream, "expected a stream for the sidebar title labels"
    assert_includes stream.inner_html, "&lt;b&gt;Dear teacher&lt;/b&gt;"
  end

  test "Save in the modal changes the time limit" do
    patch expiry_note_url(@note), params: { mode: "server", expiry: "custom", expires_at: "2030-01-01T00:00:00Z" }

    assert_redirected_to root_path(notebook_id: @notebook.id, folder_id: @folder.id, note_id: @note.id)
    assert_equal Time.utc(2030, 1, 1), @note.reload.expires_at
    assert_nil @note.expiry_duration
    assert_equal I18n.t("temporary_notes.flash.expiry_updated"), flash[:toast]
  end

  test "an invalid time limit change leaves the old one" do
    old = @note.expires_at
    patch expiry_note_url(@note), params: { expiry: "custom", expires_at: 1.day.ago.iso8601 }

    assert_equal old, @note.reload.expires_at
    assert_equal I18n.t("temporary_notes.flash.invalid_expiry"), flash[:toast]
  end

  test "the time-limit endpoint refuses a non-temporary note" do
    patch expiry_note_url(notes(:one)), params: { expiry: "1d" }
    assert_response :unprocessable_entity
  end

  # --- Getting something out ------------------------------------------------

  test "Send to Scrap appends one item, removes the temporary note, and links to the Scrap note" do
    scrap = @folder.notes.create!(notebook: @notebook, title: "Inbox", note_type: "scrap")
    scrap.scrap_items.create!(content: "existing")

    assert_difference("ScrapItem.count", 1) do
      post send_to_scrap_note_url(@note), params: { scrap_note_id: scrap.id }
    end

    assert_equal "Live body", scrap.scrap_items.reload.last.content
    assert_not Note.exists?(@note.id)
    assert_redirected_to root_path(notebook_id: @notebook.id, folder_id: @folder.id)
    assert_equal I18n.t("temporary_notes.flash.sent_to_scrap", title: "Inbox"), flash[:toast]
    assert_equal root_path(notebook_id: @notebook.id, folder_id: @folder.id, note_id: scrap.id), flash[:toast_link]["url"]

    follow_redirect!
    assert_select "[data-controller=flash-toast][data-flash-toast-link-url-value=?]", root_path(notebook_id: @notebook.id, folder_id: @folder.id, note_id: scrap.id)
  end

  test "Send to Scrap keeps the note's images, which the sent content still links to" do
    @note.images.attach(io: StringIO.new("fake image"), filename: "shot.png", content_type: "image/png")
    blob = @note.images.first.blob
    scrap = @folder.notes.create!(notebook: @notebook, title: "Inbox", note_type: "scrap")

    perform_enqueued_jobs do
      post send_to_scrap_note_url(@note), params: { scrap_note_id: scrap.id }
    end

    assert_not Note.exists?(@note.id)
    assert ActiveStorage::Blob.exists?(blob.id)
    assert_equal [ blob.id ], scrap.reload.images.map(&:blob_id)
  end

  test "Send to Scrap removes nothing when the target isn't one of the user's Scrap notes" do
    foreign = notes(:two).folder.notes.create!(notebook: notebooks(:two), title: "Foreign", note_type: "scrap")
    md = notes(:one)

    [ foreign.id, md.id, @note.id, nil ].each do |target|
      assert_no_difference("ScrapItem.count") { post send_to_scrap_note_url(@note), params: { scrap_note_id: target } }
      assert Note.exists?(@note.id)
      assert_equal I18n.t("temporary_notes.flash.send_failed"), flash[:toast]
    end
  end

  test "Send to Scrap removes nothing when the note is empty" do
    @note.update!(content: "")
    scrap = @folder.notes.create!(notebook: @notebook, title: "Inbox", note_type: "scrap")

    assert_no_difference("ScrapItem.count") { post send_to_scrap_note_url(@note), params: { scrap_note_id: scrap.id } }
    assert Note.exists?(@note.id)
    assert_equal I18n.t("temporary_notes.flash.nothing_to_send"), flash[:toast]
  end

  test "Save as Markdown note converts it in place, keeping folder and title" do
    post save_as_markdown_note_url(@note)

    @note.reload
    assert @note.md?
    assert_equal "Live draft", @note.title
    assert_nil @note.expires_at
    assert_redirected_to root_path(notebook_id: @notebook.id, folder_id: @folder.id, note_id: @note.id)
    assert_equal I18n.t("temporary_notes.flash.saved_as_markdown"), flash[:toast]
  end

  test "every form that creates or moves a temporary note holds a second submit" do
    home(note: @note)

    [ save_as_markdown_note_path(@note), send_to_scrap_note_path(@note), expiry_note_path(@note), notes_path ].each do |action|
      assert_select "form[action=?][data-controller~=submit-once]", action
      assert_select "form[action=?][data-action^=?]", action, "submit->submit-once#guard:capture "
      assert_select "form[action=?][data-action*='turbo:submit-end->submit-once#ended']", action
    end
  end

  # --- Switching to "Don't keep" (§6) ------------------------------------------

  test "the settings modal tells the switch whether the note has images, which the tab can't keep" do
    home(note: @note)
    assert_select "#temporaryNoteSettingsModal[data-temporary-note-modal-has-images-value=false]"

    @note.images.attach(io: StringIO.new("fake image"), filename: "shot.png", content_type: "image/png")
    home(note: @note)
    assert_select "#temporaryNoteSettingsModal[data-temporary-note-modal-has-images-value=true]"
  end

  test "the switch's delete answers a bare 204 and leaves no toast for the next page" do
    delete note_url(@note, moved_to_tab: 1)

    assert_response :no_content
    assert_not Note.exists?(@note.id)
    assert_nil flash[:toast]
  end

  test "the switch's delete with the sign-in gone is a redirect to sign in, and deletes nothing" do
    cookies.delete("session_id")
    delete note_url(@note, moved_to_tab: 1)

    assert_redirected_to new_session_path
    assert Note.exists?(@note.id)
  end

  test "moved_to_tab only changes a temporary note's delete" do
    md = @folder.notes.create!(notebook: @notebook, title: "Plain", note_type: "md")
    delete note_url(md, moved_to_tab: 1)

    assert_response :redirect
    assert_equal I18n.t("home.notes.flash.deleted"), flash[:toast]
  end

  test "the ways out refuse another user's temporary note" do
    sign_in_as users(:two)

    post save_as_markdown_note_url(@note)
    assert_response :not_found
    assert @note.reload.temp?
  end
end
