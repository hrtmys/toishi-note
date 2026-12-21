class Notebook < ApplicationRecord
  include Exportable
  include Positioned

  belongs_to :user
  positioned_within :user

  has_many :folders, -> { order(:position) }, dependent: :destroy
  # Expired temporary notes must still be deleted with the notebook.
  has_many :all_notes, class_name: "Note", dependent: :destroy
  has_many :notes, -> { live }

  validates :name, presence: true

  private

  def export_display_name
    name
  end
end
