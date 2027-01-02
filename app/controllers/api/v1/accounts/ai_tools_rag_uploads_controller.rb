class Api::V1::Accounts::AiToolsRagUploadsController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?
  LIMIT = 20

  def index
    AiToolsRagUpload.expire_stale!(Current.account.id)
    render json: { uploads: visible_uploads.latest_first.limit(LIMIT).map { |upload| serialize(upload) } }
  end

  def show
    render json: serialize(visible_uploads.find(params[:id]))
  end

  private

  # Uploads of deleted sources are only kept for the daily limit.
  def visible_uploads
    AiToolsRagUpload.where(account_id: Current.account.id).where.not(source_id: nil)
  end

  def serialize(upload)
    upload.as_json(only: %i[id source_id filename content_type byte_size status stage progress total pages chunks error
                            started_at finished_at created_at updated_at]).merge(
                              percent: upload.progress_percent, active: upload.active?,
                              source_name: upload.source.name
                            )
  end
end
