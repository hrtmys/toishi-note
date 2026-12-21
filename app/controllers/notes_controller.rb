class NotesController < ApplicationController
  before_action :set_live_note, only: [ :update, :expiry, :send_to_scrap, :save_as_markdown ]

  def create
    note_type = params.permit(:note_type)[:note_type].presence || "md"
    return head :unprocessable_entity unless Note.note_types.key?(note_type)

    expiry = expiry_params[:expiry].presence || Note::DEFAULT_EXPIRY if note_type == "temp"
    # Only a browser-only temporary note handing itself over (switched to a
    # time limit, or saved as Markdown) brings content and a title along.
    handoff = local_note_id if note_type.in?(%w[md temp])
    note = nil
    folder = nil
    ActiveRecord::Base.transaction do
      # Lock the folder row before reading its notebook_id, so a concurrent
      # Folder#move_to! either fully completes before this read or fully
      # waits until after — either way the new note gets a consistent
      # notebook_id instead of possibly reading a stale one mid-move. (See
      # app/models/concerns/positioned.rb for why `.lock` genuinely
      # serializes here even though SQLite drops the `FOR UPDATE` SQL
      # itself.)
      folder = Current.user.folders.lock.find(params[:folder_id])

      note = Note.create_in_folder!(folder: folder, notebook: folder.notebook, note_type: note_type,
        content: handoff ? params[:content].to_s : "", title: (params[:title].to_s if handoff),
        expiry: expiry, expires_at: expiry_params[:expires_at])
    end
    if handoff
      hand_off_local_note(handoff)
      flash[:toast] = t(note.md? ? "temporary_notes.flash.saved_as_markdown" : "temporary_notes.flash.kept_on_server")
    else
      flash[:toast] = t("home.notes.flash.created")
    end
    redirect_to root_path(notebook_id: note.notebook_id, folder_id: note.folder_id, note_id: note.id)
  rescue ActiveRecord::RecordInvalid
    # Only a temporary note's time limit can fail here (a custom time already past).
    flash[:toast] = t("temporary_notes.flash.invalid_expiry")
    redirect_to root_path(notebook_id: folder.notebook_id, folder_id: folder.id, local_note: handoff)
  end

  def update
    old_title = @note.title # keep the pre-update title so we can detect an auto-set change below

    # An explicit title marks the note as no longer eligible for
    # auto-titling. Content-only saves never carry :title.
    update_params = note_params
    if update_params.key?(:title)
      submitted = update_params[:title].to_s
      if submitted.blank?
        # Clearing the title hands control back to auto-titling instead of
        # locking in a blank.
        update_params = update_params.merge(title_customized: false)
      elsif submitted != @note.title || @note.title_customized?
        # A genuinely new title is the human taking over. Re-submitting the
        # current auto-generated value (e.g. a save racing the turbo_stream
        # title rewrite) is not, so the flag is left alone.
        update_params = update_params.merge(title_customized: true)
      end
    end

    if @note.update(update_params)
      # Told on every response so the client knows the version its next
      # save needs. Title/content share one lock_version, so editing
      # both quickly doesn't spuriously conflict with itself.
      response.set_header("X-Note-Lock-Version", @note.lock_version.to_s)

      respond_to do |format|
        format.turbo_stream do
          streams = []
          # Either the title was submitted explicitly, or auto_set_title changed it as a side effect.
          if note_params.key?(:title) || @note.title != old_title
            streams << turbo_stream.update("note_#{@note.id}_title", ERB::Util.html_escape(@note.title))
            # The same title in the sidebar's pinned and temporary-notes sections.
            streams << turbo_stream.update_all(".note-#{@note.id}-title", ERB::Util.html_escape(@note.title))

            # The client decides whether to show it, so a title being typed is never overwritten.
            if note_params.key?(:content) && @note.title != old_title
              streams << helpers.turbo_stream_action_tag(:server_value,
                targets: %(#note_title_input[data-autosave-url-value="#{note_path(@note)}"]),
                value: @note.title, "note-url": note_path(@note))
            end
          end

          # A duration slides on each content edit, so every "vanishes in" label moves with it.
          if @note.temp? && @note.saved_change_to_expires_at?
            streams << turbo_stream.update_all(".note-#{@note.id}-remaining", helpers.temporary_note_remaining(@note))
            streams << turbo_stream.update_all(".note-#{@note.id}-vanishes", helpers.temporary_note_remaining(@note, length: :long))
          end

          if streams.any?
            render turbo_stream: streams.join
          else
            head :ok
          end
        end
        format.json { head :ok }
        # A plain form submission — the Organize view's rename control,
        # which has no existing HTML-redirect path to reuse.
        format.html do
          flash[:toast] = t("home.notes.flash.renamed")
          redirect_to organize_or(root_path(notebook_id: @note.notebook_id, folder_id: @note.folder_id, note_id: @note.id))
        end
      end
    else
      respond_to do |format|
        # Same Organize rename control as above — on failure (e.g. a blank
        # title), send it back with a toast instead of a bare 422 that
        # Turbo has nothing to render.
        format.html do
          flash[:toast] = t("home.notes.flash.rename_failed")
          redirect_to organize_or(root_path(notebook_id: @note.notebook_id, folder_id: @note.folder_id, note_id: @note.id))
        end
        format.any { head :unprocessable_entity }
      end
    end
  rescue ActiveRecord::StaleObjectError
    # Rails already maps this exception to 409 by default; this rescue
    # exists to attach the current lock_version header, which a retrying
    # client needs. Conflict resolution itself is the client's job.
    response.set_header("X-Note-Lock-Version", @note.reload.lock_version.to_s)
    head :conflict
  end

  # The time-limit modal's Save for an existing temporary note.
  def expiry
    return head :unprocessable_entity unless @note.temp?

    @note.assign_expiry(expiry_params[:expiry], expiry_params[:expires_at])
    flash[:toast] = @note.save ? t("temporary_notes.flash.expiry_updated") : t("temporary_notes.flash.invalid_expiry")
    redirect_to note_home_path(@note)
  end

  # Appends the temporary note's content as one item to a Scrap note the
  # user picked, then removes the temporary note. On failure nothing is removed.
  def send_to_scrap
    return head :unprocessable_entity unless @note.temp?

    scrap_note = Current.user.notes.scrap.find_by(id: params[:scrap_note_id])
    if scrap_note.nil? || @note.content.blank?
      flash[:toast] = t(scrap_note.nil? ? "temporary_notes.flash.send_failed" : "temporary_notes.flash.nothing_to_send")
      return redirect_to note_home_path(@note)
    end

    Note.transaction do
      scrap_note.scrap_items.create!(content: @note.content)
      @note.hand_images_to!(scrap_note)
      @note.destroy!
    end
    sent_to_scrap_toast(scrap_note)
    redirect_to root_path(notebook_id: @note.notebook_id, folder_id: @note.folder_id)
  end

  # Send to Scrap for a browser-only temporary note: its content arrives
  # here for the first time. The browser removes its copy only on success.
  def send_local_to_scrap
    local_id = local_note_id
    return head :unprocessable_entity unless local_id

    folder = Current.user.folders.find_by(id: params[:folder_id])
    scrap_note = Current.user.notes.scrap.find_by(id: params[:scrap_note_id])
    content = params[:content].to_s
    if scrap_note.nil? || content.blank?
      flash[:toast] = t(scrap_note.nil? ? "temporary_notes.flash.send_failed" : "temporary_notes.flash.nothing_to_send")
      return redirect_to root_path(notebook_id: folder&.notebook_id, folder_id: folder&.id, local_note: local_id)
    end

    scrap_note.scrap_items.create!(content: content)
    sent_to_scrap_toast(scrap_note)
    hand_off_local_note(local_id)
    redirect_to root_path(notebook_id: folder&.notebook_id, folder_id: folder&.id)
  end

  def save_as_markdown
    return head :unprocessable_entity unless @note.temp?

    @note.save_as_markdown!
    flash[:toast] = t("temporary_notes.flash.saved_as_markdown")
    redirect_to note_home_path(@note)
  end

  def destroy
    note = Current.user.notes.find(params[:id])
    folder_id = note.folder_id
    notebook_id = note.notebook_id
    note.destroy!
    # Switching to "Don't keep" (temporary-note.md §6): the tab toasts on its
    # own, and only a 204 tells it the server note is really gone.
    return head :no_content if note.temp? && params[:moved_to_tab].present?

    flash[:toast] = t("home.notes.flash.deleted")
    redirect_to organize_or(root_path(notebook_id: notebook_id, folder_id: folder_id)) # back to the parent folder after deleting
  end

  def export
    note = Current.user.notes.find(params[:id])
    send_data note.to_markdown, filename: note.export_filename, type: "text/markdown"
  end

  # Drag-and-drop move — reparenting only, never a position; order stays
  # governed by pin + sort. notebook_id derives from the destination
  # folder, not the client.
  def move
    note = Current.user.notes.find(params[:id])
    target_folder = Current.user.folders.find(move_params[:target_folder_id])

    note.update!(folder: target_folder, notebook: target_folder.notebook)

    head :ok
  end

  private

  # An expired temporary note is gone for every read and write. Telling it
  # apart from a missing id lets a tab left open say "expired" (410).
  def set_live_note
    @note = Current.user.notes.find_by(id: params[:id])
    return if @note
    raise ActiveRecord::RecordNotFound unless Current.user.expired_note?(params[:id])

    return head :gone unless request.format.symbol == :html

    flash[:toast] = t("temporary_notes.flash.expired")
    redirect_to root_path
  end

  def local_note_id
    id = params[:local_note_id].to_s
    id if id.match?(Note::LOCAL_ID_FORMAT)
  end

  # The page this redirects to tells the browser to drop its copy (local_temporary_notes_controller.js).
  def hand_off_local_note(local_id)
    flash[:local_note_handed_off] = local_id
  end

  def sent_to_scrap_toast(scrap_note)
    flash[:toast] = t("temporary_notes.flash.sent_to_scrap", title: scrap_note.title)
    flash[:toast_link] = { "url" => note_home_path(scrap_note), "label" => t("temporary_notes.flash.open_scrap") }
  end

  def note_home_path(note)
    root_path(notebook_id: note.notebook_id, folder_id: note.folder_id, note_id: note.id)
  end

  def expiry_params
    params.permit(:expiry, :expires_at)
  end

  def note_params
    params.require(:note).permit(:title, :content, :is_pinned, :ai_excluded, :lock_version)
  end

  def move_params
    params.permit(:target_folder_id)
  end
end
