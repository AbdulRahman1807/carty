# app/controllers/api/v1/health_controller.rb
module Api
  module V1
    class HealthController < ApplicationController
      allow_unauthenticated_access only: [:show]

      # The Solid Queue processes bin/jobs runs (config/queue.yml, config/recurring.yml): workers
      # run jobs, the dispatcher releases scheduled ones, the scheduler enqueues recurring tasks.
      JOB_PROCESS_KINDS = %w[Worker Dispatcher Scheduler].freeze

      # Answers in the probe format load balancers and monitors read (`status`, `probe`, `services`),
      # not the render_success envelope.
      def show
        diagnostics_requested = params[:diagnostics].to_s == "true"

        # Operational diagnostics describe the infrastructure, so only the store owner may see them
        if diagnostics_requested
          if current_user.blank?
            return render json: {
              status: "unauthorized",
              error: "Authentication required for operational diagnostics",
            }, status: :unauthorized
          end

          unless store_owner?
            return render json: {
              status: "forbidden",
              error: "Store owner access required for operational diagnostics",
            }, status: :forbidden
          end
        end

        start_time = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        probe_type = (params[:probe] || params[:type]).to_s.downcase

        # 1. Liveness Probe: Verifies the application process is running and responding to HTTP
        # Does not fail on external dependency disruptions so orchestrators do not needlessly restart containers
        if probe_type == "liveness"
          return render json: {
            status: "healthy",
            probe: "liveness",
            timestamp: Time.current.iso8601,
            response_time_ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - start_time) * 1000).round(2),
            services: {
              application: { status: "up" },
            },
          }, status: :ok
        end

        # 2. Readiness Probe: Verifies critical dependencies before accepting ingress traffic
        checks = {}
        all_healthy = true

        # Application Process (never disclose PID or internal process identifiers)
        checks[:application] = { status: "up" }

        # Database Connectivity & Latency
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

        # Background Job Subsystem
        # Public health response verifies readiness without disclosing queue adapters, table names, or queue counts.
        # If SolidQueue is the configured queue adapter, missing tables indicate an unready/broken subsystem.
        begin
          queue_adapter = (ActiveJob::Base.queue_adapter_name rescue Rails.application.config.active_job.queue_adapter).to_s
          if queue_adapter == "solid_queue"
            if defined?(SolidQueue::FailedExecution) && ActiveRecord::Base.connection.table_exists?(:solid_queue_failed_executions)
              # The tables only show the queue exists: jobs run only while bin/jobs (the `worker`
              # service) is heartbeating. Without it emails stop, unpaid orders never expire and
              # refunds are never reconciled.
              stopped = stopped_job_processes
              if stopped.empty?
                checks[:jobs] = { status: "up" }
              else
                all_healthy = false
                error_msg = Rails.env.production? ? "Job worker not running" : "No live Solid Queue #{stopped.join(', ')} (bin/jobs)"
                checks[:jobs] = { status: "down", error: error_msg }
              end
            else
              all_healthy = false
              error_msg = Rails.env.production? ? "Job queue unavailable" : "SolidQueue tables missing or unavailable"
              checks[:jobs] = { status: "down", error: error_msg }
            end
          else
            checks[:jobs] = { status: "up" }
          end
        rescue StandardError => e
          all_healthy = false
          error_msg = Rails.env.production? ? "Job queue unavailable" : e.message
          checks[:jobs] = { status: "down", error: error_msg }
        end

        # Cache Store
        # Public health response tests read/write capability without disclosing internal Ruby cache store class names
        begin
          test_key = "health_check_ping_#{SecureRandom.hex(4)}"
          Rails.cache.write(test_key, "pong", expires_in: 10.seconds)
          cached_val = Rails.cache.read(test_key)
          Rails.cache.delete(test_key)
          if cached_val == "pong"
            checks[:cache] = { status: "up" }
          else
            all_healthy = false
            checks[:cache] = { status: "degraded", error: "Cache read/write verification failed" }
          end
        rescue StandardError => e
          all_healthy = false
          error_msg = Rails.env.production? ? "Cache store degraded" : e.message
          checks[:cache] = { status: "degraded", error: error_msg }
        end

        # Mailer Delivery Subsystem
        # Public response reports readiness without leaking SMTP host, ports, or delivery methods
        delivery_method = ActionMailer::Base.delivery_method
        if Rails.env.production?
          has_mailer = ENV["RESEND_API_KEY"].present? || ENV["SMTP_ADDRESS"].present?
          if delivery_method == :smtp && has_mailer
            checks[:mailer] = { status: "up" }
          elsif ENV["MAIL_DELIVERY_METHOD"] == "log"
            checks[:mailer] = { status: "degraded", warning: "Production emails written to log only" }
          else
            all_healthy = false
            checks[:mailer] = { status: "down", error: "ActionMailer unconfigured in production" }
          end
        else
          checks[:mailer] = { status: "up" }
        end

        total_duration = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - start_time) * 1000).round(2)
        overall_status = all_healthy ? "healthy" : "degraded"
        http_status = all_healthy ? :ok : :service_unavailable

        response_payload = {
          status: overall_status,
          probe: "readiness",
          timestamp: Time.current.iso8601,
          response_time_ms: total_duration,
          services: checks,
        }

        # Privileged operational diagnostics: Only provided when explicitly requested by an authorized admin
        if diagnostics_requested
          diagnostics = {}
          begin
            queue_adapter = (ActiveJob::Base.queue_adapter_name rescue Rails.application.config.active_job.queue_adapter).to_s
            if queue_adapter == "solid_queue" && defined?(SolidQueue::FailedExecution) && ActiveRecord::Base.connection.table_exists?(:solid_queue_failed_executions)
              diagnostics[:jobs] = {
                queue_adapter: "solid_queue",
                pending_jobs: SolidQueue::ReadyExecution.count,
                failed_jobs: SolidQueue::FailedExecution.count,
              }
            else
              diagnostics[:jobs] = {
                queue_adapter: queue_adapter,
              }
            end
          rescue StandardError => e
            diagnostics[:jobs] = { error: e.message }
          end

          diagnostics[:cache] = {
            store: Rails.cache.class.name.demodulize.underscore,
          }

          response_payload[:diagnostics] = diagnostics
        end

        render json: response_payload, status: http_status
      end

      private

      # The kinds with no process that heartbeated within Solid Queue's own alive threshold.
      def stopped_job_processes
        alive = SolidQueue::Process.where(last_heartbeat_at: SolidQueue.process_alive_threshold.ago..).distinct.pluck(:kind)
        JOB_PROCESS_KINDS - alive
      end
    end
  end
end
