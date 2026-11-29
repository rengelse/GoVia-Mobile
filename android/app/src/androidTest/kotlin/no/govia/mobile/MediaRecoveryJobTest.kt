package no.govia.mobile

import android.app.job.JobScheduler
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MediaRecoveryJobTest {
    @Test fun persistentRecoveryRegistrationIsIdempotentAndRemovable() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val scheduler = context.getSystemService(JobScheduler::class.java)
        MediaRecoveryJob.disarm(context)
        try {
            MediaRecoveryJob.arm(context)
            MediaRecoveryJob.arm(context)
            val jobs = scheduler.allPendingJobs.filter { it.service.className == MediaRecoveryJob::class.java.name }
            assertEquals(1, jobs.size)
            assertTrue(jobs.single().isPersisted)
        } finally {
            MediaRecoveryJob.disarm(context)
        }
        assertFalse(scheduler.allPendingJobs.any { it.service.className == MediaRecoveryJob::class.java.name })
    }
}
