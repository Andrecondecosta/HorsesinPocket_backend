class ApplicationController < ActionController::API
  # Dá ao Active Storage o endereço do pedido, para gerar endereços de ficheiros (blob.url)
  include ActiveStorage::SetCurrent
  before_action :authorized
  before_action :set_security_headers


  def authorized
    render json: { error: 'Unauthorized' }, status: :unauthorized unless logged_in?
  end

  def logged_in?
    !!current_user
  end

  def current_user
    @current_user ||= begin
      if decoded_token
        user_id = decoded_token[0]['user_id']
        User.find_by(id: user_id)
      end
    end
  end

  def decoded_token
    if auth_header
      token = auth_header.split(' ')[1]
      begin
        JWT.decode(token, Rails.application.credentials.secret_key_base, true, algorithm: 'HS256')
      rescue JWT::ExpiredSignature
        nil
      rescue JWT::DecodeError
        nil
      end
    end
  end

  def auth_header
    request.headers['Authorization']
  end

  def encode_token(payload)
    JWT.encode(payload.merge(exp: 30.days.from_now.to_i), Rails.application.credentials.secret_key_base)
  end
  def authorize_admin
    unless current_user&.admin?
      render json: { error: 'Acesso negado' }, status: :forbidden
    end
  end

  def create_log(action:, horse_name:, recipient:, user_id: nil)
    Log.create!(
      action: action,
      horse_name: horse_name,
      recipient: recipient,
      user_id: user_id || current_user&.id, # Usa `user_id` se fornecido, senão tenta `current_user.id`
      created_at: Time.current
    )
  end

private

  def set_security_headers
    response.set_header('Cross-Origin-Opener-Policy', 'same-origin')
    response.set_header('Cross-Origin-Embedder-Policy', 'unsafe-none')
  end

end
