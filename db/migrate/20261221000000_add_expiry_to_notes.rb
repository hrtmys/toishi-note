class AddExpiryToNotes < ActiveRecord::Migration[8.1]
  def change
    # A temporary note's time limit; every read path filters on it, so it is indexed.
    add_column :notes, :expires_at, :datetime
    # "1d"/"1w"/"1m" slides expires_at on each content edit; nil means expires_at is a fixed time.
    add_column :notes, :expiry_duration, :string
    add_index :notes, :expires_at
  end
end
