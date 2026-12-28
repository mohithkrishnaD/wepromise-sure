# Job telemetry tracking disabled in this air-gapped local build.
class JobUsageTracking
  def call(_worker, _job, _queue)
    yield
  end
end
