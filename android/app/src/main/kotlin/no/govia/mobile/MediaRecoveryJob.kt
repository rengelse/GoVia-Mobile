package no.govia.mobile

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context

/** Android-managed fallback for accepted jobs, including reboot. No second uploader. */
class MediaRecoveryJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        return try {
            MediaEngineHost.obtain(applicationContext)
            // Runtime will cancel this job once the durable queue is idle.
            true
        } catch (_: Exception) {
            jobFinished(params, true)
            true
        }
    }
    override fun onStopJob(params: JobParameters): Boolean = true

    companion object {
        private const val ID = 16301
        fun arm(context: Context) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (scheduler.getPendingJob(ID) != null) return
            val job = JobInfo.Builder(ID, ComponentName(context, MediaRecoveryJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPersisted(true)
                .setMinimumLatency(30_000L)
                .setBackoffCriteria(30_000L, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
                .build()
            check(scheduler.schedule(job) == JobScheduler.RESULT_SUCCESS) { "Media recovery scheduling failed" }
        }
        fun disarm(context: Context) {
            context.getSystemService(JobScheduler::class.java).cancel(ID)
        }
    }
}
