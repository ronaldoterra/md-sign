# frozen_string_literal: true

describe 'Member role access' do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account:, role: User::ADMIN_ROLE) }
  let(:member) { create(:user, account:, role: User::MEMBER_ROLE) }
  let(:other_member) { create(:user, account:, role: User::MEMBER_ROLE) }

  # Built without documents so the spec does not depend on PDF processing.
  def build_template(author, name)
    Template.create!(account:, author:, name:, folder: account.default_template_folder,
                     submitters: [{ 'name' => 'First Party', 'uuid' => SecureRandom.uuid }],
                     fields: [], schema: [])
  end

  let!(:private_template) { build_template(admin, 'Partner loan agreement') }
  let!(:shared_template) { build_template(admin, 'Team NDA') }
  let!(:member_template) { build_template(member, 'Member offer letter') }
  let!(:other_member_template) { build_template(other_member, 'Other member doc') }

  let!(:admin_private_submission) do
    create(:submission, :with_submitters, template: private_template, created_by_user: admin)
  end
  let!(:admin_shared_submission) do
    create(:submission, :with_submitters, template: shared_template, created_by_user: admin)
  end
  let!(:member_shared_submission) do
    create(:submission, :with_submitters, template: shared_template, created_by_user: member)
  end

  before do
    create(:template_access, template: shared_template, user: nil, user_id: TemplateAccess::ALL_MEMBERS_ID)
  end

  describe 'Ability' do
    let(:ability) { Ability.new(member) }

    it 'limits templates to own and team-shared' do
      expect(Template.accessible_by(ability).pluck(:id))
        .to contain_exactly(shared_template.id, member_template.id)

      expect(ability.can?(:read, shared_template)).to be(true)
      expect(ability.can?(:update, shared_template)).to be(false)
      expect(ability.can?(:destroy, shared_template)).to be(false)
      expect(ability.can?(:update, member_template)).to be(true)
      expect(ability.can?(:read, private_template)).to be(false)
      expect(ability.can?(:read, other_member_template)).to be(false)
    end

    it 'limits submissions and submitters to the ones the member sent' do
      expect(Submission.accessible_by(ability).pluck(:id)).to contain_exactly(member_shared_submission.id)
      expect(Submitter.accessible_by(ability).pluck(:submission_id).uniq).to eq([member_shared_submission.id])
      expect(ability.can?(:read, admin_shared_submission)).to be(false)
      expect(ability.can?(:read, admin_private_submission.submitters.first)).to be(false)
      expect(ability.can?(:create, shared_template.submissions.new(account:))).to be(true)
    end

    it 'blocks account settings, other users and integrations' do
      expect(ability.can?(:manage, account)).to be(false)
      expect(ability.can?(:read, AccountConfig.new(account:))).to be(false)
      expect(ability.can?(:read, EncryptedConfig.new(account:, key: EncryptedConfig::EMAIL_SMTP_KEY))).to be(false)
      expect(ability.can?(:read, WebhookUrl.new(account:))).to be(false)
      expect(ability.can?(:read, admin)).to be(false)
      expect(ability.can?(:create, User.new(account:))).to be(false)
      expect(ability.can?(:manage, member)).to be(true)
      expect(ability.can?(:manage, :mcp)).to be(false)
      expect(ability.can?(:manage, TemplateAccess.new(template: member_template))).to be(false)
    end

    it 'keeps admins unrestricted' do
      admin_ability = Ability.new(admin)

      expect(Template.accessible_by(admin_ability).count).to eq(4)
      expect(Submission.accessible_by(admin_ability).count).to eq(3)
      expect(admin_ability.can?(:manage, TemplateAccess.new(template: private_template))).to be(true)
    end
  end

  describe 'web pages' do
    before { sign_in(member) }

    it 'hides private templates from the dashboard' do
      get '/'

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('Team NDA', 'Member offer letter')
      expect(response.body).not_to include('Partner loan agreement', 'Other member doc')
    end

    it 'denies opening a private template' do
      get "/templates/#{private_template.id}"

      expect(response).to redirect_to(root_path)
    end

    it 'denies previewing a private template' do
      get "/templates/#{private_template.id}/preview"

      expect(response).to redirect_to(root_path)
    end

    it 'allows opening a shared template but only lists own submissions' do
      get "/templates/#{shared_template.id}"

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(submission_path(member_shared_submission))
      expect(response.body).not_to include(submission_path(admin_shared_submission))
    end

    it 'denies opening an admin submission' do
      get "/submissions/#{admin_private_submission.id}"

      expect(response).to redirect_to(root_path)
    end

    it 'denies downloading an admin submission' do
      submitter = admin_private_submission.submitters.first

      get "/submitters/#{submitter.id}/download"

      expect(response).to redirect_to(root_path)
    end

    it 'only lists own submissions on the submissions dashboard' do
      get '/submissions'

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(submission_path(member_shared_submission))
      expect(response.body).not_to include(submission_path(admin_private_submission))
      expect(response.body).not_to include(submission_path(admin_shared_submission))
    end

    it 'denies account settings' do
      %w[/settings/account /settings/webhooks /settings/api /settings/email /settings/storage
         /settings/personalization /settings/notifications].each do |path|
        get path

        expect(response).to redirect_to(root_path), "expected #{path} to be denied"
      end
    end

    it 'does not list other users' do
      get '/settings/users'

      expect(response.body).not_to include(admin.email)
    end

    it 'cannot invite users' do
      expect do
        post '/users', params: { user: { email: 'new@example.com', first_name: 'New', role: 'admin' } }
      end.not_to change(User, :count)
    end

    it 'cannot promote itself to admin' do
      put "/users/#{member.id}", params: { user: { role: 'admin' } }

      expect(member.reload.role).to eq(User::MEMBER_ROLE)
    end

    it 'cannot share templates with the team' do
      post "/templates/#{member_template.id}/team_share"

      expect(response).to redirect_to(root_path)
      expect(member_template.template_accesses).to be_empty
    end
  end

  describe 'team sharing by admins' do
    before { sign_in(admin) }

    it 'shares and unshares a template' do
      post "/templates/#{private_template.id}/team_share"

      expect(Ability.new(member).can?(:read, private_template.reload)).to be(true)

      delete "/templates/#{private_template.id}/team_share"

      expect(Ability.new(member).can?(:read, private_template.reload)).to be(false)
    end
  end
end
