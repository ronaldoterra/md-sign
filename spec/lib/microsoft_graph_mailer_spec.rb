# frozen_string_literal: true

RSpec.describe MicrosoftGraphMailer do
  let(:env) do
    {
      'ENTRA_TENANT_ID' => 'tenant-1',
      'ENTRA_CLIENT_ID' => 'client-1',
      'ENTRA_CLIENT_SECRET' => 'secret-1',
      'GRAPH_MAIL_SENDER' => 'sign@example.com'
    }
  end

  let(:token_url) { 'https://login.microsoftonline.com/tenant-1/oauth2/v2.0/token' }
  let(:send_url) { 'https://graph.microsoft.com/v1.0/users/sign%40example.com/sendMail' }

  let(:mail) do
    Mail.new(from: 'Acme <sign@example.com>', to: 'signer@example.org', bcc: 'archive@example.com',
             subject: 'Please sign', body: 'Hello')
  end

  around do |example|
    original = env.keys.index_with { |k| ENV.fetch(k, nil) }
    env.each { |k, v| ENV[k] = v }
    Rails.cache.delete(described_class::TOKEN_CACHE_KEY)

    example.run
  ensure
    original.each { |k, v| ENV[k] = v }
  end

  before do
    stub_request(:post, token_url).to_return(
      status: 200, body: { access_token: 'graph-token', expires_in: 3600 }.to_json
    )
  end

  it 'is enabled only when the sender and Entra credentials are set' do
    expect(described_class.enabled?).to be(true)

    ENV['GRAPH_MAIL_SENDER'] = ''

    expect(described_class.enabled?).to be(false)
  end

  it 'sends the MIME message, including Bcc, through Graph' do
    send_stub = stub_request(:post, send_url)
                .with(headers: { 'Authorization' => 'Bearer graph-token', 'Content-Type' => 'text/plain' })
                .to_return(status: 202)

    described_class.new.deliver!(mail)

    expect(send_stub).to have_been_requested
    expect(a_request(:post, send_url).with do |req|
      mime = Base64.decode64(req.body)
      mime.include?('Subject: Please sign') && mime.include?('Bcc: archive@example.com')
    end).to have_been_made
    expect(a_request(:post, token_url).with(body: hash_including('grant_type' => 'client_credentials',
                                                                 'scope' => 'https://graph.microsoft.com/.default')))
      .to have_been_made
  end

  it 'reuses the cached token' do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    stub_request(:post, send_url).to_return(status: 202)

    2.times { described_class.new.deliver!(mail) }

    expect(a_request(:post, token_url)).to have_been_made.once
  end

  it 'raises on a Graph error' do
    stub_request(:post, send_url).to_return(status: 403, body: '{"error":{"code":"ErrorAccessDenied"}}')

    expect { described_class.new.deliver!(mail) }.to raise_error(described_class::Error, /403/)
  end

  it 'drops the cached token after a 403 so the retry gets a fresh one' do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    stub_request(:post, send_url).to_return({ status: 403, body: '{}' }, { status: 202 })

    expect { described_class.new.deliver!(mail) }.to raise_error(described_class::Error, /403/)
    described_class.new.deliver!(mail)

    expect(a_request(:post, token_url)).to have_been_made.twice
  end

  it 'routes application mail through Graph from the sender mailbox' do
    allow(Rails.env).to receive(:production?).and_return(true)

    message = Mail.new(from: 'Jane Doe <info@docuseal.com>', to: 'x@example.org')

    ActionMailerConfigsInterceptor.delivering_email(message)

    expect(message.delivery_method).to be_a(described_class)
    expect(message[:from].to_s).to eq('Jane Doe <sign@example.com>')
  end
end
