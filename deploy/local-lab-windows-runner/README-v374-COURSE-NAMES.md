# v374 course-specific Local Lab acceptance test

The v374 acceptance-test script creates a separate test VM using the selected course name as the complete VM name.

| Course selection | VM name |
|---|---|
| DevOps | `NextGen-DevOps` |
| DevSecOps-Practitioner | `NextGen-DevSecOps-Practitioner` |
| DevSecOps-Specialist | `NextGen-DevSecOps-Specialist` |
| GenAI-LLM-Practitioner | `NextGen-GenAI-LLM-Practitioner` |
| AI-Powered-DevSecOps | `NextGen-AI-Powered-DevSecOps` |

Run the test script with the matching `-CourseName` value. An explicit `-VmName` still overrides the generated name.

The production `NextGen-LocalLabRunner-v322.ps1` retains its job-specific VM identifier. That identifier prevents two students/jobs in the same course from colliding; it is intentionally not replaced with a shared course-only name.

This is a test-only Rocky Linux acceptance-test change. It does not modify Student Portal, Admin Portal, Supabase functions, database schema, or existing VM artifacts.
