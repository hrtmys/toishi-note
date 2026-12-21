require "test_helper"

# Request logs print request.filtered_parameters, so what users write
# (docs/product/temporary-note.md §3) must be [FILTERED] there.
class ParameterLoggingTest < ActionDispatch::IntegrationTest
  LOCAL_ID = "0123456789abcdef0123456789abcdef".freeze

  setup do
    sign_in_as users(:one)
    @notebook = users(:one).notebooks.create!(name: "Drafts")
    @folder = @notebook.folders.create!(name: "Prompts")
  end

  test "a browser-only note's title and content handed to the server are filtered from the log" do
    post notes_url, params: { note_type: "md", folder_id: @folder.id, local_note_id: LOCAL_ID, title: "Secret title", content: "Secret body" }

    filtered = request.filtered_parameters
    assert_equal "[FILTERED]", filtered["title"]
    assert_equal "[FILTERED]", filtered["content"]
    assert_equal LOCAL_ID, filtered["local_note_id"]
    assert_equal "Secret body", Note.order(:id).last.content
  end

  test "an autosave's nested note title and content are filtered from the log" do
    note = Note.create_in_folder!(folder: @folder, notebook: @notebook, note_type: "md", content: "")
    patch note_url(note), params: { note: { title: "Secret title", content: "Secret body" } }, as: :turbo_stream

    assert_equal({ "title" => "[FILTERED]", "content" => "[FILTERED]" }, request.filtered_parameters["note"])
    assert_equal "Secret body", note.reload.content
  end
end
