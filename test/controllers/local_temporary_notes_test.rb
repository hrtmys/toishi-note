require "test_helper"

# Browser-only temporary notes (docs/product/temporary-note.md §3, §5, §6): the
# server renders only an empty shell and row templates, and takes the content
# only when the user hands it over (Save as Markdown, a time limit, Send to Scrap).
class LocalTemporaryNotesTest < ActionDispatch::IntegrationTest
  LOCAL_ID = "0123456789abcdef0123456789abcdef".freeze

  setup do
    sign_in_as users(:one)
    @notebook = users(:one).notebooks.create!(name: "Drafts")
    @folder = @notebook.folders.create!(name: "Prompts")
    @scrap = Note.create_in_folder!(folder: @folder, notebook: @notebook, note_type: "scrap", content: "")
  end

  def open_local(id = LOCAL_ID)
    get root_url(notebook_id: @notebook.id, folder_id: @folder.id, local_note: id)
  end

  # --- The empty shell -------------------------------------------------------

  test "a local note opens in the Markdown editor shell with nothing of the note in it" do
    open_local

    assert_response :success
    assert_select "[data-controller~='local-temporary-note'][data-local-temporary-note-id-value=?]", LOCAL_ID do
      assert_select "#note_title_input:not([value])"
      assert_select "#note_title_input[data-controller~='autosave']", count: 0
      assert_select "textarea[name='note[content]']", text: ""
      # Saved to this tab only: no autosave and no image upload to the server.
      assert_select "textarea[data-controller~='autosave'], textarea[data-controller~='image-upload']", count: 0
      assert_select "textarea[data-controller~='list-continuation'][data-controller~='editor-shortcuts']"
      assert_select "[data-editor-target=previewArea]"
      assert_select "button[data-action='click->temporary-note#copy']"
      assert_select "button[data-bs-target='#temporaryNoteSettingsModal'][title=?]", I18n.t("temporary_notes.local.caveat") do
        assert_select "span", text: I18n.t("temporary_notes.local.kept_label")
      end
      assert_select "i.bi-window"
      assert_select "i.bi-clock-history", count: 0
    end
    assert_select "meta[name=turbo-cache-control][content=no-cache]"
  end

  test "the shell's fields that carry the note to the server are empty until the click" do
    open_local

    assert_select "[data-local-note-field]" do |fields|
      assert fields.all? { |field| field["value"].blank? }
    end
    assert_select "#sendToScrapModal form[action=?]", send_local_to_scrap_notes_path
    assert_select "form[action=?] input[name=note_type][value=md]", notes_path
    assert_select "#temporaryNoteSettingsModal" do
      assert_select "[data-temporary-note-modal-local-value=true]"
      assert_select "form[action=?][method=post]", notes_path
      assert_select "input[name=mode][value=local][checked]"
      assert_select "input[name=mode][value=server]:not([checked])"
      assert_select "input[name=expiry][value='1w'][checked]"
    end
  end

  test "every form that hands the note over holds a second submit, and the modal's own check runs before the hand-off" do
    open_local

    [ send_local_to_scrap_notes_path, notes_path ].each do |action|
      assert_select "form[action=?][data-controller~=submit-once][data-action^=?]", action, "submit->submit-once#guard:capture "
    end
    assert_select "#temporaryNoteSettingsModal form[data-action*=?]", "submit->temporary-note-modal#submit submit->local-temporary-note#handOff"
  end

  test "the shell's wording never calls it secure or private" do
    open_local

    text = css_select("[data-controller~='local-temporary-note']").map { |node| node.text + node.to_html }.join
    assert_no_match(/secure|private|安全|プライベート|非公開/i, text)
  end

  test "only a well-formed local id opens the shell" do
    [ "not-hex", "#{LOCAL_ID}0", "<script>", LOCAL_ID.upcase ].each do |bad|
      open_local(bad)
      assert_select "[data-controller~='local-temporary-note']", count: 0
    end
  end

  test "a server note id wins over a local one" do
    note = Note.create_in_folder!(folder: @folder, notebook: @notebook, note_type: "md", content: "Server body")
    get root_url(notebook_id: @notebook.id, folder_id: @folder.id, note_id: note.id, local_note: LOCAL_ID)

    assert_select "[data-controller~='local-temporary-note']", count: 0
    assert_select "textarea[name='note[content]']", text: "Server body"
  end

  # --- What every page gives the browser to place rows ---------------------

  test "the page carries the user id, the folder map, and row templates, and no note data" do
    other = users(:two).notebooks.create!(name: "Theirs").folders.create!(name: "Hidden")
    get root_url(notebook_id: @notebook.id, folder_id: @folder.id)

    assert_select "meta[name=current-user-id][content=?]", users(:one).id.to_s
    container = css_select("[data-controller~='local-temporary-notes']").first
    folders = JSON.parse(container["data-local-temporary-notes-folders-value"])
    assert_equal({ "notebook_id" => @notebook.id, "label" => "Drafts / Prompts" }, folders[@folder.id.to_s])
    assert_nil folders[other.id.to_s]
    assert_equal @folder.id.to_s, container["data-local-temporary-notes-current-folder-id-value"]

    assert_select "template[data-local-temporary-notes-target=fileRowTemplate] li[data-note-sort-target=item] i.bi-window"
    assert_select "template[data-local-temporary-notes-target=sidebarRowTemplate]", 0
    assert_select "template[data-local-temporary-notes-target=organizeRowTemplate] .organize-drag-handle"
    assert_select "#temporary-notes-list", 0
  end

  test "an empty folder's empty state can be hidden once a local row is placed there" do
    empty = @notebook.folders.create!(name: "Empty")
    get root_url(notebook_id: @notebook.id, folder_id: empty.id)

    assert_select "#notes-list[data-folder-id=?] p[data-local-temporary-notes-target=emptyFiles]", empty.id.to_s
  end

  test "sign-out clears this tab's local notes before the request leaves" do
    get root_url

    assert_select "form[action=?][data-controller=local-notes-sign-out][data-action='submit->local-notes-sign-out#clear']", session_path
  end

  test "the admin page's sign-out clears them too" do
    sign_in_as users(:admin)
    get admin_users_url

    assert_select "form[action=?][data-controller=local-notes-sign-out][data-action='submit->local-notes-sign-out#clear']", session_path
  end

  test "Organize has a hidden group for local notes whose folder is gone" do
    get root_url(organize: true)

    assert_select "ul.d-none[data-local-temporary-notes-target=organizeOrphans] ul[data-organize-target=localOrphanList]"
  end

  # Organize's group links each such note to a URL with no folder (localNoteUrl).
  test "a local note whose folder is gone opens from a URL without a folder" do
    get root_url(local_note: LOCAL_ID)

    assert_response :success
    assert_select "[data-controller~='local-temporary-note'][data-local-temporary-note-id-value=?]", LOCAL_ID
  end

  # --- Save as Markdown and a time limit: create with the handed-over content ---

  test "Save as Markdown creates a Markdown note from the content and tells the page to drop the local copy" do
    assert_difference("Note.count") do
      post notes_url, params: { folder_id: @folder.id, note_type: "md", title: "", content: "先生へ\n本文", local_note_id: LOCAL_ID }
    end

    note = Note.order(:id).last
    assert_predicate note, :md?
    assert_equal "先生へ\n本文", note.content
    assert_equal "先生へ", note.title
    assert_not note.title_customized?
    assert_redirected_to root_path(notebook_id: @notebook.id, folder_id: @folder.id, note_id: note.id)
    assert_equal I18n.t("temporary_notes.flash.saved_as_markdown"), flash[:toast]

    follow_redirect!
    assert_select "[data-local-temporary-notes-handed-off-value=?]", LOCAL_ID
  end

  test "a customized title is kept" do
    post notes_url, params: { folder_id: @folder.id, note_type: "md", title: "My title", content: "body", local_note_id: LOCAL_ID }

    note = Note.order(:id).last
    assert_equal "My title", note.title
    assert_predicate note, :title_customized?
  end

  test "choosing a time limit creates a server temporary note with the content" do
    post notes_url, params: { folder_id: @folder.id, note_type: "temp", expiry: "1d", content: "Draft", local_note_id: LOCAL_ID }

    note = Note.order(:id).last
    assert_predicate note, :temp?
    assert_equal "Draft", note.content
    assert_in_delta 1.day.from_now, note.expires_at, 5.seconds
    assert_equal I18n.t("temporary_notes.flash.kept_on_server"), flash[:toast]
    assert_equal LOCAL_ID, flash[:local_note_handed_off]
  end

  test "a past custom time creates nothing and returns to the local note, which stays" do
    assert_no_difference("Note.count") do
      post notes_url, params: { folder_id: @folder.id, note_type: "temp", expiry: "custom", expires_at: 1.hour.ago.iso8601,
        content: "Draft", local_note_id: LOCAL_ID }
    end

    assert_redirected_to root_path(notebook_id: @notebook.id, folder_id: @folder.id, local_note: LOCAL_ID)
    assert_nil flash[:local_note_handed_off]
  end

  test "content is only taken from a local note handing itself over" do
    post notes_url, params: { folder_id: @folder.id, note_type: "md", title: "Injected", content: "Injected" }
    note = Note.order(:id).last
    assert_equal "", note.content
    assert_equal I18n.t("notes.default_title.md"), note.title

    post notes_url, params: { folder_id: @folder.id, note_type: "scrap", content: "Injected", local_note_id: LOCAL_ID }
    assert_equal "", Note.order(:id).last.content
    assert_nil flash[:local_note_handed_off]

    post notes_url, params: { folder_id: @folder.id, note_type: "md", content: "Injected", local_note_id: "../../etc" }
    assert_equal "", Note.order(:id).last.content
  end

  test "handing over into another user's folder is refused" do
    other = users(:two).notebooks.create!(name: "Theirs").folders.create!(name: "Hidden")

    assert_no_difference("Note.count") do
      post notes_url, params: { folder_id: other.id, note_type: "md", content: "x", local_note_id: LOCAL_ID }
    end
    assert_response :not_found
  end

  # --- Send to Scrap --------------------------------------------------------

  test "Send to Scrap appends the content as one item, links to the Scrap note, and drops the local copy" do
    assert_difference("@scrap.scrap_items.count") do
      post send_local_to_scrap_notes_url, params: { scrap_note_id: @scrap.id, content: "AIへのプロンプト", folder_id: @folder.id, local_note_id: LOCAL_ID }
    end

    assert_equal "AIへのプロンプト", @scrap.scrap_items.last.content
    assert_redirected_to root_path(notebook_id: @notebook.id, folder_id: @folder.id)
    assert_equal I18n.t("temporary_notes.flash.sent_to_scrap", title: @scrap.title), flash[:toast]
    assert_equal root_path(notebook_id: @notebook.id, folder_id: @folder.id, note_id: @scrap.id), flash[:toast_link]["url"]
    assert_equal LOCAL_ID, flash[:local_note_handed_off]
  end

  test "Send to Scrap works for a note whose folder is gone" do
    post send_local_to_scrap_notes_url, params: { scrap_note_id: @scrap.id, content: "x", local_note_id: LOCAL_ID }

    assert_redirected_to root_path
    assert_equal LOCAL_ID, flash[:local_note_handed_off]
  end

  test "Send to Scrap drops nothing when the target isn't one of the user's Scrap notes" do
    foreign_folder = users(:two).notebooks.create!(name: "Theirs").folders.create!(name: "Hidden")
    foreign = Note.create_in_folder!(folder: foreign_folder, notebook: foreign_folder.notebook, note_type: "scrap", content: "")
    md = Note.create_in_folder!(folder: @folder, notebook: @notebook, note_type: "md", content: "")

    [ foreign.id, md.id, nil ].each do |target|
      assert_no_difference("ScrapItem.count") do
        post send_local_to_scrap_notes_url, params: { scrap_note_id: target, content: "x", folder_id: @folder.id, local_note_id: LOCAL_ID }
      end
      assert_redirected_to root_path(notebook_id: @notebook.id, folder_id: @folder.id, local_note: LOCAL_ID)
      assert_equal I18n.t("temporary_notes.flash.send_failed"), flash[:toast]
      assert_nil flash[:local_note_handed_off]
    end
  end

  test "Send to Scrap drops nothing when the content is blank" do
    assert_no_difference("ScrapItem.count") do
      post send_local_to_scrap_notes_url, params: { scrap_note_id: @scrap.id, content: " \n ", local_note_id: LOCAL_ID }
    end
    assert_equal I18n.t("temporary_notes.flash.nothing_to_send"), flash[:toast]
    assert_nil flash[:local_note_handed_off]
  end

  test "Send to Scrap needs a well-formed local id" do
    assert_no_difference("ScrapItem.count") do
      post send_local_to_scrap_notes_url, params: { scrap_note_id: @scrap.id, content: "x", local_note_id: "nope" }
    end
    assert_response :unprocessable_entity
  end
end
