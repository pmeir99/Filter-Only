// Inspect every Actions run and attempt from the first self-hosted Filter Only build.
module.exports = async ({github, context, core}) => {
  const actions = github.rest.actions, repo = context.repo;
  const runs = await github.paginate(actions.listWorkflowRunsForRepo, {
    ...repo, created: '>=2026-12-01T22:03:00Z', per_page: 100
  });
  const history = [];
  for (const run of runs.filter(r => r.id >= 46755694983)) {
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
  core.info('Reviewed '+history.length+' workflow attempts.');
};
