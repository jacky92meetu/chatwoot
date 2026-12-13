class Api::V1::Accounts::N8nRagUploadsController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?
  LIMIT = 20

  def index
    N8nRagUpload.expire_stale!(Current.account.id)
    render json: { uploads: N8nRagUpload.where(account_id: Current.account.id)
                                          .latest_first.limit(LIMIT).map { |upload| serialize(upload) } }
  end

  def show
    upload = N8nRagUpload.find_by!(id: params[:id], account_id: Current.account.id)
    render json: serialize(upload)
  end

  private

  def serialize(upload)
    upload.as_json(only: %i[id source_id filename content_type byte_size status stage progress total pages chunks error
                            started_at finished_at created_at updated_at]).merge(
                              percent: upload.progress_percent, active: upload.active?,
                              source_name: upload.source.name
                            )
  end
end
