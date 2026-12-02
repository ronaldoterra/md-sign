# frozen_string_literal: true

require 'jwt'

# Microsoft Entra ID (Azure AD) sign-in using the OpenID Connect
# authorization code flow. Configured with ENTRA_TENANT_ID, ENTRA_CLIENT_ID
# and ENTRA_CLIENT_SECRET; ENTRA_REDIRECT_URI optionally pins the callback URL.
module EntraId
  Error = Class.new(StandardError)

  SCOPE = 'openid profile email'
  JWKS_CACHE_KEY = 'entra_id_jwks'

  module_function

  def enabled?
    tenant_id.present? && client_id.present? && client_secret.present?
  end

  def tenant_id
    ENV.fetch('ENTRA_TENANT_ID', nil)
  end

  def client_id
    ENV.fetch('ENTRA_CLIENT_ID', nil)
  end

  def client_secret
    ENV.fetch('ENTRA_CLIENT_SECRET', nil)
  end

  def base_url
    "https://login.microsoftonline.com/#{tenant_id}"
  end

  def issuer
    "#{base_url}/v2.0"
  end

  def authorize_url(redirect_uri:, state:, nonce:)
    query = {
      client_id:,
      response_type: 'code',
      redirect_uri:,
      response_mode: 'query',
      scope: SCOPE,
      state:,
      nonce:,
      prompt: 'select_account'
    }

    "#{base_url}/oauth2/v2.0/authorize?#{query.to_query}"
  end

  # Exchanges the authorization code and returns the verified ID token claims.
  def fetch_claims(code:, redirect_uri:, nonce:)
    resp = Faraday.post("#{base_url}/oauth2/v2.0/token",
                        URI.encode_www_form(client_id:, client_secret:, code:, redirect_uri:,
                                            grant_type: 'authorization_code', scope: SCOPE),
                        'Content-Type' => 'application/x-www-form-urlencoded')

    body = JSON.parse(resp.body)

    raise Error, "Token request failed: #{body['error']}" unless resp.success? && body['id_token'].present?

    claims = decode_id_token(body['id_token'])

    raise Error, 'Invalid nonce' unless ActiveSupport::SecurityUtils.secure_compare(claims['nonce'].to_s, nonce.to_s)
    raise Error, 'Invalid tenant' unless claims['tid'] == tenant_id

    claims
  rescue Faraday::Error, JSON::ParserError, JWT::DecodeError => e
    raise Error, e.message
  end

  def decode_id_token(id_token)
    JWT.decode(id_token, nil, true,
               algorithms: ['RS256'],
               jwks: jwks_loader,
               iss: issuer, verify_iss: true,
               aud: client_id, verify_aud: true,
               verify_iat: true, verify_expiration: true)[0]
  end

  def jwks_loader
    lambda do |options|
      Rails.cache.delete(JWKS_CACHE_KEY) if options[:kid_not_found]

      Rails.cache.fetch(JWKS_CACHE_KEY, expires_in: 12.hours) do
        resp = Faraday.get("#{base_url}/discovery/v2.0/keys")

        raise Error, 'Unable to load signing keys' unless resp.success?

        JSON.parse(resp.body)
      end
    end
  end

  def email_from_claims(claims)
    (claims['email'].presence || claims['preferred_username'].presence).to_s.strip.downcase
  end
end
