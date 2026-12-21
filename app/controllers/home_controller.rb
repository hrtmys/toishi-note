class HomeController < ApplicationController
  def index
    # Admin accounts manage logins only — they never see the notebook UI.
    return redirect_to admin_users_path if Current.user.admin?

    # Organize and Todos are both modes of the main pane, not separate
    # pages — they need the same context resolved below, to render and
    # for their "back" link.
    @organize = params[:organize].present?
    @todos = params[:todos].present?
    @todos_view = params[:view].in?(%w[project due]) ? params[:view] : "project"

    @notebooks = Current.user.notebooks

    # Resolution order: the URL param, then wherever the user last left
    # off, then the first notebook. #find_by against @notebooks/@folders
    # (both Current.user-scoped) also means a stale last_folder_id from a
    # notebook other than @current_notebook is silently ignored rather
    # than leaking a folder that doesn't belong under it.
    @current_notebook = @notebooks.find_by(id: params[:notebook_id]) ||
                         @notebooks.find_by(id: Current.user.last_notebook_id) ||
                         @notebooks.first

    if @current_notebook
      # includes(:notebook): the sidebar's per-folder rename/delete forms
      # call folder.notebook for their URLs, which would otherwise be one
      # query per folder row.
      @folders = @current_notebook.folders.includes(:notebook)
      @current_folder = @folders.find_by(id: params[:folder_id]) ||
                         @folders.find_by(id: Current.user.last_folder_id) ||
                         @folders.first
      # Pinned-first, newest-updated-first — the default a fresh page load
      # starts from; the sidebar's sort toggle re-sorts client-side.
      @notes = @current_folder ? @current_folder.notes.order(is_pinned: :desc, updated_at: :desc) : []
    else
      @folders = []
      @current_folder = nil
      @notes = []
    end

    remember_last_position

    @current_note = Current.user.notes.find_by(id: params[:note_id])
    # A browser-only temporary note opens in an empty shell; its body never leaves the tab.
    @local_note_id = params[:local_note].to_s if @current_note.nil? && params[:local_note].to_s.match?(Note::LOCAL_ID_FORMAT)

    # last_viewed_at is pure view history — update_column, never #touch,
    # so merely reading a note doesn't bump updated_at and corrupt the
    # default sidebar order / "Updated" sort button.
    @current_note&.update_column(:last_viewed_at, Time.current)

    # Feeds the Ctrl+P palette's initial state so opening it costs no
    # round trip.
    @palette_notes = Current.user.notes.recently_viewed

    @pinned_notes = Current.user.notes.pinned
    @temporary_notes = Current.user.notes.temporary_by_expiry
    # Send to Scrap's picker, only needed while a temporary note is open.
    @scrap_targets = @current_note&.temp? || @local_note_id ? Current.user.notes.scrap_targets : []
    # Lets this tab place its browser-only notes in their folders and name them.
    # One plucked query: the folders association already joins notebooks.
    @local_note_folders = Current.user.folders.pluck("folders.id", "folders.notebook_id", "notebooks.name", "folders.name")
      .to_h { |id, notebook_id, notebook_name, name| [ id, { notebook_id: notebook_id, label: "#{notebook_name} / #{name}" } ] }

    # A normal page load pays nothing for this — only the Todos mode
    # loads either query, and only the one its active view needs.
    if @todos
      if @todos_view == "due"
        @todo_items = Current.user.open_todo_items_by_due
      else
        @todo_notes = Current.user.open_todo_notes
      end
      @excluded_todos_count = Current.user.excluded_todos_count
    end
  end

  private
    # update_columns, not #update: this is view history, not a user edit,
    # and it must never run a validation/callback pass on every page load.
    def remember_last_position
      return if Current.user.last_notebook_id == @current_notebook&.id &&
                Current.user.last_folder_id == @current_folder&.id

      Current.user.update_columns(last_notebook_id: @current_notebook&.id, last_folder_id: @current_folder&.id)
    end
end
