// Inspect every Actions run and attempt from the first self-hosted Filter Only build.
module.exports = async ({github, context, core}) => {
  const actions = github.rest.actions, repo = context.repo;
  const runs = await github.paginate(actions.listWorkflowRunsForRepo, {
    ...repo, per_page: 100
  });
  const history = [];
  for (const run of runs) {
    for (let attempt = 1; attempt <= run.run_attempt; attempt++) {
      const jobs = await github.paginate(actions.listJobsForWorkflowRunAttempt, {
        ...repo, run_id: run.id, attempt_number: attempt, per_page: 100
      });
      history.push({run: run.id, workflow:run.name, attempt, branch:run.head_branch,
        jobs: jobs.map(j=>({name:j.name, result:j.conclusion, runner:j.runner_name,
          steps:j.steps.map(s=>({name:s.name,result:s.conclusion,seconds:
            s.completed_at && s.started_at ? (Date.parse(s.completed_at)-Date.parse(s.started_at))/1000 : null}))}))});
    }
  }
  require('fs').writeFileSync('runner-history.json',JSON.stringify(history));
  const groups = new Map();
  for (const attempt of history) for (const job of attempt.jobs) {
    if (!job.runner || job.runner.startsWith("GitHub Actions")) continue;
    for (const step of job.steps.filter(s => s.seconds != null)) {
      const key = JSON.stringify([job.runner, step.name]);
      const durations = groups.get(key) || [];
      durations.push(step.seconds);
      groups.set(key, durations);
    }
  }
  const rows = Array.from(groups, ([key, times]) => {
    times.sort((a,b) => a-b);
    return [...JSON.parse(key), String(times.length), String(times[Math.ceil(times.length/2)-1]), String(times[Math.ceil(times.length*.95)-1])];
  });
  await core.summary.addHeading("Runner step timings").addTable([["Runner","Step","Count","Median seconds","p95 seconds"], ...rows]).write();
  core.info('Reviewed '+history.length+' workflow attempts.');
};
