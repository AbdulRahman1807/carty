# frozen_string_literal: true

module Api
  module V1
    module Admin
      # The store's About and FAQ pages (Admin › Online store › Pages), for owners and staff. Saving
      # replaces both pages with what was sent; an empty page is the same as no page.
      class StorePagesController < ApplicationController
        include ResponseRenderingConcern

        before_action :require_store_team!

        # GET /api/v1/admin/store_pages
        def show
          render_success(payload)
        end

        # PUT /api/v1/admin/store_pages { about: "text", faq: [{ question, answer }] }
        def update
          about = page("about")
          faq = page("faq")
          about.body = params[:about].to_s if params.key?(:about)
          faq.entries = faq_params if params.key?(:faq)

          saved = StorePage.transaction do
            changed = [about, faq].select(&:changed?)
            raise ActiveRecord::Rollback unless [about, faq].all?(&:valid?)

            changed.each(&:save!)
            if changed.any?
              ActivityEvent.record!(action: "store_content.updated", actor: current_user, store: current_store,
                                    metadata: { pages: changed.map(&:slug) })
            end
            true
          end

          if saved
            render_success(payload, nil, "Pages saved")
          else
            errors = [about, faq].flat_map { |record| record.errors.full_messages }
            render_error("common.validation_error", errors.to_sentence, :unprocessable_entity)
          end
        end

        private

        def page(slug)
          @pages ||= StorePage.where(org_id: current_store.id).index_by(&:slug)
          @pages[slug] ||= StorePage.new(org_id: current_store.id, slug: slug)
        end

        def payload
          { about: page("about").body.to_s, faq: page("faq").entries }
        end

        def faq_params
          Array(params[:faq]).map { |entry| entry.respond_to?(:permit) ? entry.permit(:question, :answer).to_h : {} }
        end
      end
    end
  end
end
