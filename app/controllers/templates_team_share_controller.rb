# frozen_string_literal: true

class TemplatesTeamShareController < ApplicationController
  load_and_authorize_resource :template

  before_action do
    authorize!(:manage, TemplateAccess.new(template: @template))
  end

  def create
    @template.template_accesses.find_or_create_by!(user_id: TemplateAccess::ALL_MEMBERS_ID)

    redirect_back fallback_location: template_path(@template), notice: 'Template is now shared with team members.'
  end

  def destroy
    @template.template_accesses.where(user_id: TemplateAccess::ALL_MEMBERS_ID).destroy_all

    redirect_back fallback_location: template_path(@template), notice: 'Template is no longer shared with team members.'
  end
end
