# frozen_string_literal: true

class Ability
  include CanCan::Ability

  def initialize(user)
    return if user.blank?

    user.member? ? member_abilities(user) : admin_abilities(user)
  end

  private

  def admin_abilities(user)
    can %i[read create update], Template, Abilities::TemplateConditions.collection(user) do |template|
      Abilities::TemplateConditions.entity(template, user:, ability: 'manage')
    end

    can :destroy, Template, account_id: user.account_id
    can :manage, TemplateFolder, account_id: user.account_id
    can :manage, TemplateSharing, template: { account_id: user.account_id }
    can :manage, TemplateAccess, template: { account_id: user.account_id }
    can :manage, Submission, account_id: user.account_id
    can :manage, Submitter, account_id: user.account_id
    can :manage, User, account_id: user.account_id
    can :manage, EncryptedConfig, account_id: user.account_id
    can :manage, EncryptedUserConfig, user_id: user.id
    can :manage, AccountConfig, account_id: user.account_id
    can :manage, UserConfig, user_id: user.id
    can :manage, Account, id: user.account_id
    can :manage, AccessToken, user_id: user.id
    can :manage, McpToken, user_id: user.id
    can :manage, WebhookUrl, account_id: user.account_id

    can :manage, :mcp
  end

  # Members only see templates they created or that an admin shared with the
  # team, and only the documents they sent themselves. They have no access to
  # account settings, other users, API tokens, webhooks or MCP.
  def member_abilities(user)
    can :manage, Template, account_id: user.account_id, author_id: user.id
    can :read, Template, account_id: user.account_id,
                         template_accesses: { user_id: [user.id, TemplateAccess::ALL_MEMBERS_ID] }

    can :read, TemplateFolder, account_id: user.account_id
    can :manage, TemplateFolder, account_id: user.account_id, author_id: user.id

    can :create, Submission, account_id: user.account_id
    can :manage, Submission, account_id: user.account_id, created_by_user_id: user.id
    can :manage, Submitter, account_id: user.account_id, submission: { created_by_user_id: user.id }

    can :manage, User, id: user.id
    can :manage, UserConfig, user_id: user.id
    can :manage, EncryptedUserConfig, user_id: user.id
  end
end
