module course_platform @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-11-30"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// An online course platform. An instructor opens a course, uploads a lesson
// video and writes a quiz; a Node consumer probes the video through an external
// transcoder, a Go consumer keeps per-student completion counters in Redis, a
// Python service grades quiz answers, and a second Node consumer writes the
// certificate to S3 and mails it. Three runtimes, three consumers and six
// external systems.

type Course = {
  id: string,
  instructorId: string,
  instructorEmail: string,
  title: string,
  summary: string,
  priceCents: int,
  status: string,
  createdAt: datetime
}

// status: processing | ready | failed.
type Lesson = {
  id: string,
  courseId: string,
  title: string,
  position: int,
  videoKey: string,
  durationSec: int,
  status: string,
  createdAt: datetime,
  readyAt: datetime?
}

type Enrollment = {
  id: string,
  courseId: string,
  studentId: string,
  studentEmail: string,
  status: string,
  createdAt: datetime
}

type LessonProgress = {
  id: string,
  courseId: string,
  lessonId: string,
  studentId: string,
  status: string,
  completedAt: datetime
}

// The answer key never leaves the database: submitQuiz sends it to the Python
// grader and stores only the resulting attempt.
type Quiz = {
  id: string,
  courseId: string,
  lessonId: string,
  answerKey: list<string>,
  passScore: int,
  createdAt: datetime
}

type QuizAttempt = {
  id: string,
  courseId: string,
  lessonId: string,
  studentId: string,
  score: int,
  correct: int,
  total: int,
  passed: bool,
  createdAt: datetime
}

// status: queued | issued.
type Certificate = {
  id: string,
  courseId: string,
  studentId: string,
  studentEmail: string,
  serial: string,
  s3Key: string,
  status: string,
  createdAt: datetime,
  issuedAt: datetime?
}

type CourseStats = {
  lessons: int,
  enrollments: int,
  completions: int,
  certificates: int
}

type GraderResult = {
  score: int,
  correct: int,
  total: int,
  passed: bool
}

type ProgressStats = {
  completed: int,
  lastLesson: string
}

type TranscodeResult = {
  durationSec: int,
  rendition: string,
  checksum: string
}

error Unauthorized
error Invalid
error NotFound
error Forbidden
error Conflict

// The video probe/transcode vendor. The smoke run starts a host mock on 8094.
external service TranscoderApi : http {
  contract {
    op inspect(sizeBytes: int, name: string) -> TranscodeResult {
      route: "POST /v1/inspect"
    }
  }
}

// The Python grader owns answer comparison, so the edge never re-implements it.
external service GraderApi : http {
  contract {
    op grade(answers: list<string>, key: list<string>, passScore: int) -> GraderResult {
      route: "POST /v1/grade"
    }
  }
}

// The Go progress service is the live counter; the edge asks it before issuing
// a certificate instead of recomputing completion from SQL rows.
external service ProgressApi : http {
  contract {
    op progressStats(courseId: string, studentId: string) -> ProgressStats {
      route: "GET /v1/progress/:courseId/:studentId"
    }
  }
}

// The edge, the video consumer and the certificate consumer. It owns Postgres,
// the queue, S3, Mailpit and Keycloak.
service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update,
          store.count, store.aggregate,
          events.publish, events.dead,
          files.putBytes, files.getBytes,
          mail.send, auth.actor, uuid.new,
          TranscoderApi.inspect, GraderApi.grade, ProgressApi.progressStats
    deny net, fs, exec
  }

  rules {
    unique Enrollment.(courseId, studentId)
    unique LessonProgress.(lessonId, studentId)
    unique Quiz.lessonId
    unique Certificate.(courseId, studentId)
  }

  contract {
    // Any authenticated user can teach: the actor becomes the instructor.
    auth op createCourse(title: string, summary: string, priceCents: int, instructorEmail: email) -> Course {
      route: "POST /v1/courses"
      effects: store.insert, auth.actor, uuid.new
      errors: Unauthorized, Invalid
      post: result.id != null
      on error Unauthorized: title != null
      on error Invalid: title != null
    }

    // A course is visible only after it has at least one ready lesson.
    auth op publishCourse(courseId: string) -> Course {
      route: "POST /v1/courses/:courseId/publish"
      status: 200
      effects: store.fetch, store.count, store.update, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: courseId != null
      on error NotFound: courseId != null
      on error Forbidden: courseId != null
      on error Conflict: courseId != null
    }

    // The video bytes go to S3 first; the queue only carries the lesson id, so
    // the object never travels through the queue.
    auth op addLesson(courseId: string, title: string, position: int, video: string) -> Lesson {
      route: "POST /v1/courses/:courseId/lessons"
      effects: store.fetch, store.insert, files.putBytes, events.publish,
              auth.actor, uuid.new
      errors: Unauthorized, Invalid, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: courseId != null
      on error Invalid: video != null
      on error NotFound: courseId != null
      on error Forbidden: courseId != null
    }

    auth op addQuiz(courseId: string, lessonId: string, answers: list<string>, passScore: int) -> Quiz {
      route: "POST /v1/courses/:courseId/lessons/:lessonId/quiz"
      effects: store.fetch, store.find, store.insert, auth.actor, uuid.new
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: courseId != null
      on error Invalid: answers != null
      on error NotFound: lessonId != null
      on error Forbidden: courseId != null
      on error Conflict: lessonId != null
    }

    public op listCourses() -> list<Course> {
      route: "GET /v1/courses"
      effects: store.find
      errors: none
      post: result != null
    }

    public op lessons(courseId: string) -> list<Lesson> {
      route: "GET /v1/courses/:courseId/lessons"
      effects: store.fetch, store.find
      errors: Invalid, NotFound
      post: result != null
      on error Invalid: courseId != null
      on error NotFound: courseId != null
    }

    // Enrolment is idempotent: the replay returns the same row with 200 and
    // does not send a second welcome letter.
    auth op enroll(courseId: string, studentEmail: email) -> Enrollment {
      route: "POST /v1/courses/:courseId/enrollments"
      status: created 201, existed 200
      effects: store.fetch, store.find, store.insert, mail.send,
              auth.actor, uuid.new
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: courseId != null
      on error NotFound: courseId != null
      on error Forbidden: courseId != null
      on error Conflict: courseId != null
    }

    auth op myEnrollments() -> list<Enrollment> {
      route: "GET /v1/enrollments"
      effects: store.find, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    // The SQL row is the durable record; the Go consumer keeps the live
    // counter in kv from the same event.
    auth op completeLesson(courseId: string, lessonId: string) -> LessonProgress {
      route: "POST /v1/courses/:courseId/lessons/:lessonId/complete"
      status: created 201, existed 200
      effects: store.fetch, store.find, store.insert, events.publish,
              auth.actor, uuid.new
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: courseId != null
      on error NotFound: lessonId != null
      on error Forbidden: courseId != null
      on error Conflict: lessonId != null
    }

    // The Python service compares each answer with the hidden key and answers
    // score/correct/total/passed; the edge stores the attempt.
    auth op submitQuiz(courseId: string, lessonId: string, answers: list<string>) -> QuizAttempt {
      route: "POST /v1/courses/:courseId/lessons/:lessonId/quiz/attempt"
      effects: store.fetch, store.find, store.insert, auth.actor, uuid.new,
              GraderApi.grade
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: courseId != null
      on error Invalid: answers != null
      on error NotFound: lessonId != null
      on error Forbidden: courseId != null
      on error Conflict: lessonId != null
    }

    // Issuing is intentionally cross-runtime: the number of completed lessons
    // comes from the Go service's Go counter, not from a fresh SQL count.
    auth op requestCertificate(courseId: string) -> Certificate {
      route: "POST /v1/courses/:courseId/certificate"
      status: created 201, existed 200
      effects: store.fetch, store.find, store.count, store.insert,
              events.publish, auth.actor, uuid.new, ProgressApi.progressStats
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: courseId != null
      on error NotFound: courseId != null
      on error Forbidden: courseId != null
      on error Conflict: courseId != null
    }

    auth op certificateFile(certificateId: string) -> bytes {
      route: "GET /v1/certificates/:certificateId/file"
      file: "application/json", "certificate.json"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result != null
      on error Unauthorized: certificateId != null
      on error NotFound: certificateId != null
      on error Forbidden: certificateId != null
      on error Conflict: certificateId != null
    }

    auth op stats(courseId: string) -> CourseStats {
      route: "GET /v1/courses/:courseId/stats"
      effects: store.fetch, store.count, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result != null
      on error Unauthorized: courseId != null
      on error NotFound: courseId != null
      on error Forbidden: courseId != null
    }

    public op dead() -> list<string> {
      route: "GET /v1/dead"
      effects: events.dead
      errors: none
      post: result != null
    }

    // Consumer 1: probe the uploaded video through the vendor, write a manifest
    // to S3, flip the lesson to ready and tell the instructor. A redelivery of
    // a ready lesson is a no-op.
    job transcodeLesson(lessonId: string) {
      on: events.videos
      retry: 3
      effects: store.fetch, store.update, files.getBytes, files.putBytes,
              mail.send, TranscoderApi.inspect
      errors: none
    }

    // Consumer 2: render the certificate JSON, write it to S3, mark it issued
    // and mail the student. A redelivery after the flip is a no-op.
    job issueCertificate(certificateId: string) {
      on: events.certificates
      retry: 3
      effects: store.fetch, store.update, files.putBytes, mail.send
      errors: none
    }
  }
}

// Go progress service. It owns no SQL and no S3: it consumes lesson-completion
// events, deduplicates them with a kv marker and keeps one counter per
// (course, student). The edge reads the same counter over HTTP.
service Progress : http {
  language: go
  uses calcs: kv
  uses events: queue

  effects {
    allow calcs.get, calcs.set, calcs.has
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/progress/ping"
      post: result.ok
    }

    public op progressStats(courseId: string, studentId: string) -> ProgressStats {
      route: "GET /v1/progress/:courseId/:studentId"
      post: result.completed >= 0
    }

    job track(courseId: string, studentId: string, lessonId: string) {
      on: events.progress
      retry: 3
    }
  }
}

// Python answer grader. Stdlib only; the answer key arrives over the internal
// endpoint and never reaches a client.
service Grader : http {
  language: python

  contract {
    public op grade(answers: list<string>, key: list<string>, passScore: int) -> GraderResult {
      route: "POST /v1/grade"
      status: 200
      post: result.score >= 0
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind calcs -> redis(host: "queue", port: 6379)
  bind TranscoderApi -> endpoint(url: "http://localhost:8094")
  bind GraderApi -> endpoint(url: "http://service-grader:3000")
  bind ProgressApi -> endpoint(url: "http://service-progress:3000")
  deploy docker
}
