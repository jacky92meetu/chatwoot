class Api::V1::Accounts::AiToolsAiGapFaqEntriesController < Api::V1::Accounts::BaseController
  include AiAvailabilityGuard
  before_action :check_admin_authorization?
  before_action :ensure_ai_enabled!, only: %i[create update]
  before_action :fetch_entry, only: [:update, :destroy]

  def index
    entries = AiToolsAiGapFaqEntry.where(account_id: Current.account.id).order(:created_at, :id)
    render json: entries.map { |entry| serialize(entry) }
  end

  def create
    entry = manager.create(question: params[:question], answer: params[:answer])
    render json: serialize(entry), status: :created
  rescue Ai::GapFaqEntryManager::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def update
    entry = manager.update(@entry, question: params[:question], answer: params[:answer])
    render json: serialize(entry)
  rescue Ai::GapFaqEntryManager::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def destroy
    manager.destroy(@entry)
    head :no_content
  rescue Ai::GapFaqEntryManager::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  def manager
    Ai::GapFaqEntryManager.new(account: Current.account, user: Current.user)
  end

  def fetch_entry
    @entry = AiToolsAiGapFaqEntry.where(account_id: Current.account.id).find(params[:id])
  end

  def serialize(entry)
    entry.as_json(only: %i[id question answer origin auto_approved query_id created_at updated_at])
  end
end
