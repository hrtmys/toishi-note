# Physically deletes expired temporary notes, images included. Every read
# path already hides them the moment they expire (Note.live), so this only
# reclaims space and can run as rarely as weekly.
class TemporaryNoteSweepJob < ApplicationJob
  queue_as :default

  def perform
    Note.expired.find_each do |note|
      note.images.purge
      note.destroy!
    end
  end
end
