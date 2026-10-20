# app/controllers/api/v1/health_controller.rb
module Api
  module V1
    class HealthController < ApplicationController
      allow_unauthenticated_access only: [:show]

      def show
        start_time = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        checks = {}
        all_healthy = true

        # 1. Application Process (exclude Process.pid to avoid process reconnaissance disclosure)
        checks[:application] = { status: "up" }

        # 2. Database Connectivity & Query Latency
        begin
          db_start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          ActiveRecord::Base.connection.execute("SELECT 1")
          db_latency = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - db_start) * 1000).round(2)
          checks[:database] = { status: "up", latency_ms: db_latency }
        rescue StandardError => e
          all_healthy = false
          error_msg = Rails.env.production? ? "Database service unavailable" : e.message
          checks[:database] = { status: "down", error: error_msg }
        end

        # 3. Background Job Subsystem
        begin
          if defined?(SolidQueue::FailedExecution) && ActiveRecord::Base.connection.table_exists?(:solid_queue_failed_executions)
            failed_count = SolidQueue::FailedExecution.count
            ready_count = SolidQueue::ReadyExecution.count
            checks[:jobs] = {
              status: "up",
              queue_adapter: "solid_queue",
              pending_jobs: ready_count,
              failed_jobs: failed_count
            }
          else
            checks[:jobs] = {
              status: "up",
              queue_adapter: Rails.application.config.active_job.queue_adapter.to_s
            }
          end
        rescue StandardError => e
          all_healthy = false
          error_msg = Rails.env.production? ? "Job queue unavailable" : e.message
          checks[:jobs] = { status: "down", error: error_msg }
        end

        # 4. Cache Store
        begin
          test_key = "health_check_ping_#{SecureRandom.hex(4)}"
          Rails.cache.write(test_key, "pong", expires_in: 10.seconds)
          cached_val = Rails.cache.read(test_key)
          Rails.cache.delete(test_key)
          checks[:cache] = {
            status: cached_val == "pong" ? "up" : "degraded",
            store: Rails.cache.class.name.demodulize.underscore
          }
        rescue StandardError => e
          error_msg = Rails.env.production? ? "Cache store degraded" : e.message
          checks[:cache] = { status: "degraded", error: error_msg }
        end

        # 5. Mailer Delivery Subsystem
        delivery_method = ActionMailer::Base.delivery_method
        if Rails.env.production?
          has_mailer = ENV["RESEND_API_KEY"].present? || ENV["SMTP_ADDRESS"].present?
          if delivery_method == :smtp && has_mailer
            checks[:mailer] = { status: "up", delivery_method: "smtp" }
          elsif ENV["ALLOW_LOG_MAILER_IN_PRODUCTION"] == "true"
            checks[:mailer] = { status: "degraded", delivery_method: "log", warning: "Production emails written to log only" }
          else
            all_healthy = false
            checks[:mailer] = { status: "down", error: "ActionMailer unconfigured in production" }
          end
        else
          checks[:mailer] = { status: "up", delivery_method: delivery_method.to_s }
        end

        total_duration = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - start_time) * 1000).round(2)
        overall_status = all_healthy ? "healthy" : "degraded"
        http_status = all_healthy ? :ok : :service_unavailable

        render json: {
          status: overall_status,
          timestamp: Time.current.iso8601,
          response_time_ms: total_duration,
          services: checks
        }, status: http_status
      end
    end
  end
end

