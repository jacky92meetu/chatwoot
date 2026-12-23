class Api::V1::Accounts::AiToolsLimitsController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?

  def show
    render json: { limits: AiTools::Limits.status(Current.account.id), ai_usage: Ai::UsageSummary.for(Current.account.id) }
  end

  def ai_usage
    range = usage_date_range
    return if performed?

    render json: Ai::UsageSummary.for(Current.account.id, **range)
  end

  private

  def usage_date_range
    start_raw = params[:start_date].to_s.strip
    end_raw = params[:end_date].to_s.strip
    return {} if start_raw.blank? && end_raw.blank?

    start_on = parse_usage_date(start_raw)
    end_on = parse_usage_date(end_raw)
    if start_on.nil? || end_on.nil? || start_on > end_on
      render json: { error: 'Invalid date range. Enter a valid start and end date.' }, status: :unprocessable_entity
      return nil
    end
    { start_date: start_on, end_date: end_on }
  end

  def parse_usage_date(value)
    return nil if value.blank?

    Date.iso8601(value)
  rescue ArgumentError
    nil
  end
end
