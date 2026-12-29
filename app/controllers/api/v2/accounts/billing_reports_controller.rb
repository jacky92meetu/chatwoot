class Api::V2::Accounts::BillingReportsController < Api::V1::Accounts::BaseController
  before_action :check_admin_or_superadmin_authorization?

  def index
    render json: V2::Reports::BillingReportBuilder.new(Current.account).list
  end

  def show
    render json: V2::Reports::BillingReportBuilder.new(Current.account).show(params[:id])
  rescue ActiveRecord::RecordNotFound
    head :not_found
  end
end
