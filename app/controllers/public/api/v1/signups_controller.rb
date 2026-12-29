class Public::Api::V1::SignupsController < PublicController
  before_action :check_signup_enabled
  before_action :validate_captcha

  def create
    user, = AccountBuilder.new(
      email: signup_params[:email], user_password: signup_params[:password],
      account_name: signup_params[:account_name], user_full_name: signup_params[:user_full_name],
      locale: signup_params[:locale]
    ).perform
    return render json: { error: 'Signup failed' }, status: :unprocessable_entity unless user

    render json: { message: 'Account created', email: user.email }, status: :created
  rescue CustomExceptions::Account::InvalidEmail, CustomExceptions::Account::UserExists,
         CustomExceptions::Account::UserErrors, ActiveRecord::RecordInvalid => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  def signup_params
    params.permit(:email, :password, :account_name, :user_full_name, :locale)
  end

  def check_signup_enabled
    raise ActionController::RoutingError, 'Not Found' unless GlobalConfigService.account_signup_enabled?
  end

  def validate_captcha
    raise ActionController::InvalidAuthenticityToken, 'Invalid Captcha' unless ChatwootCaptcha.new(params[:h_captcha_client_response]).valid?
  end
end
