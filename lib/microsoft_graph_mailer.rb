# frozen_string_literal: true

# ActionMailer delivery method that sends through Microsoft Graph
# (POST /users/{sender}/sendMail) with the Entra ID app's client credentials.
#
# Configured with ENTRA_TENANT_ID, ENTRA_CLIENT_ID, ENTRA_CLIENT_SECRET and
# GRAPH_MAIL_SENDER (the mailbox messages are sent from). The Entra app needs
# the Mail.Send application permission, ideally limited to that one mailbox
# with an Exchange application access policy.
class MicrosoftGraphMailer
  Error = Class.new(StandardError)

  GRAPH_URL = 'https://graph.microsoft.com/v1.0'
  TOKEN_CACHE_KEY = 'microsoft_graph_mail_token'

  # Graph rejects request bodies over 4 MB; the MIME message is sent base64
  # encoded, which adds a third.
  MAX_MIME_SIZE = 2_900_000

  # Attachment budget kept under MAX_MIME_SIZE so completed documents fit.
  MAX_ATTACHMENTS_SIZE = 2_500_000

  attr_accessor :settings

  def self.enabled?
    sender.present? && EntraId.tenant_id.present? && EntraId.client_id.present? && EntraId.client_secret.present?
  end

  def self.sender
    ENV.fetch('GRAPH_MAIL_SENDER', nil).presence
  end

  def initialize(settings = {})
    @settings = settings
  end

  def deliver!(mail)
    mail[:bcc]&.include_in_headers = true

    mime = mail.encoded

    raise Error, "Message is #{mime.bytesize} bytes, over the Graph limit" if mime.bytesize > MAX_MIME_SIZE

    resp = Faraday.post("#{GRAPH_URL}/users/#{ERB::Util.url_encode(self.class.sender)}/sendMail",
                        Base64.strict_encode64(mime),
                        'Authorization' => "Bearer #{access_token}",
                        'Content-Type' => 'text/plain')

    return resp if resp.status == 202

    # A token issued before a permission was granted keeps failing with 403
    # until it expires, so drop it and let the retry fetch a fresh one.
    Rails.cache.delete(TOKEN_CACHE_KEY) if [401, 403].include?(resp.status)

    raise Error, "Graph sendMail failed (#{resp.status}): #{resp.body.to_s.first(500)}"
  end

  private

  def access_token
    cached = Rails.cache.read(TOKEN_CACHE_KEY)

    return cached if cached

    resp = Faraday.post("https://login.microsoftonline.com/#{EntraId.tenant_id}/oauth2/v2.0/token",
                        URI.encode_www_form(client_id: EntraId.client_id,
                                            client_secret: EntraId.client_secret,
                                            scope: 'https://graph.microsoft.com/.default',
                                            grant_type: 'client_credentials'),
                        'Content-Type' => 'application/x-www-form-urlencoded')

    body = JSON.parse(resp.body)

    raise Error, "Graph token request failed: #{body['error_description'] || body['error']}" unless resp.success?

    Rails.cache.write(TOKEN_CACHE_KEY, body['access_token'], expires_in: [body['expires_in'].to_i - 300, 60].max)

    body['access_token']
  end
end
