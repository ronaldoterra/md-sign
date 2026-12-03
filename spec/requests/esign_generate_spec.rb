# frozen_string_literal: true

describe 'Generate MagikDev Sign certificate' do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account:, role: User::ADMIN_ROLE) }
  let(:member) { create(:user, account:, role: User::MEMBER_ROLE) }

  before do
    EncryptedConfig.create!(account:, key: EncryptedConfig::ESIGN_CERTS_KEY,
                            value: GenerateCertificate.call.transform_values(&:to_pem))
  end

  it 'creates a MagikDev Sign certificate and makes it the default' do
    sign_in(admin)

    post '/settings/esign/generate'

    expect(response).to redirect_to(settings_esign_path)

    pkcs = Accounts.load_signing_pkcs(account)

    expect(pkcs.certificate.subject.to_s).to include('CN=MagikDev Sign')
    expect(pkcs.ca_certs.map { |c| c.subject.to_s }).to include(a_string_including('CN=MagikDev Sign Root CA'))
    expect(Accounts.load_trusted_certs(account).map { |c| c.subject.to_s })
      .to include(a_string_including('CN=MagikDev Sign Root CA'), a_string_including('CN=DocuSeal Root CA'))
  end

  it 'does not create a second one' do
    sign_in(admin)

    2.times { post '/settings/esign/generate' }

    custom = EncryptedConfig.find_by(account:, key: EncryptedConfig::ESIGN_CERTS_KEY).value['custom']

    expect(custom.count { |e| e['name'] == 'MagikDev Sign' }).to eq(1)
  end

  it 'is not available to members' do
    sign_in(member)

    post '/settings/esign/generate'

    expect(EncryptedConfig.find_by(account:, key: EncryptedConfig::ESIGN_CERTS_KEY).value['custom']).to be_nil
  end
end
