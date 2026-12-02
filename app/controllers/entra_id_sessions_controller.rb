# frozen_string_literal: true

class EntraIdSessionsController < ApplicationController
  SESSION_KEY = :entra_id_auth

  skip_before_action :authenticate_user!
  skip_before_action :maybe_redirect_to_setup
  skip_authorization_check

  before_action :ensure_enabled

  def new
    state = SecureRandom.urlsafe_base64(32)
    nonce = SecureRandom.urlsafe_base64(32)

    session[SESSION_KEY] = { 'state' => state, 'nonce' => nonce, 'created_at' => Time.current.to_i }

    redirect_to EntraId.authorize_url(redirect_uri:, state:, nonce:), allow_other_host: true
  end

  def create
    stored = session.delete(SESSION_KEY) || {}

    return fail_sign_in('Microsoft sign-in was cancelled.') if params[:error].present?
    return fail_sign_in unless valid_state?(stored)

    claims = EntraId.fetch_claims(code: params[:code].to_s, redirect_uri:, nonce: stored['nonce'])
    email = EntraId.email_from_claims(claims)
    user = User.active.find_by(email:) if email.present?

    return fail_sign_in("No DocuSeal user exists for #{email.presence || 'this Microsoft account'}.") unless user
    return fail_sign_in(I18n.t('devise.failure.locked')) unless user.active_for_authentication?

    sign_in(:user, user)

    redirect_to after_sign_in_path_for(user)
  rescue EntraId::Error => e
    Rails.logger.warn("Entra ID sign-in failed: #{e.message}")

    fail_sign_in
  end

  private

  def ensure_enabled
    redirect_to new_user_session_path unless EntraId.enabled?
  end

  def valid_state?(stored)
    stored['state'].present? && params[:state].present? &&
      Time.current.to_i - stored['created_at'].to_i < 10.minutes &&
      ActiveSupport::SecurityUtils.secure_compare(stored['state'], params[:state].to_s)
  end

  def redirect_uri
    ENV['ENTRA_REDIRECT_URI'].presence || "#{request.base_url}/auth/entra_id/callback"
  end

  def fail_sign_in(message = 'Microsoft sign-in failed. Please try again.')
    redirect_to new_user_session_path, alert: message
  end
end
