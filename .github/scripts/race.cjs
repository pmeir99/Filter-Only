const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
const labels = ['macos-26', 'macos-15', 'xcode-27'];

exports.coordinate = async ({ github, context, core }) => {
  const repo = context.repo, git = github.rest.git, actions = github.rest.actions;
  const race = context.runId + '-' + process.env.GITHUB_RUN_ATTEMPT;
  const branch = 'filter-only-races/' + race, claim = 'tags/filter-only-claim-' + race;
  const runs = async () => (await actions.listWorkflowRuns({...repo, workflow_id:'build.yml', branch, event:'workflow_dispatch'})).data.workflow_runs;
  const cancel = async (id) => {
    try { await actions.cancelWorkflowRun({...repo, run_id:id, request:{parseSuccessResponseBody:false}}); }
    catch (e) { if (![404,409,422].includes(e.status) && !(e.status >= 500)) throw e; }
  };
  await git.createRef({...repo, ref:'refs/heads/'+branch, sha:context.sha});
  let winner, success = false;
  try {
    const submissions = await Promise.allSettled(labels.map(label => actions.createWorkflowDispatch({
      ...repo, workflow_id:'build.yml', ref:branch, inputs:{parent:race, label, number:process.env.GITHUB_RUN_NUMBER},
      request:{parseSuccessResponseBody:false}
    })));
    if (submissions.every(x => x.status === 'rejected' && x.reason.status < 500)) throw submissions[0].reason;
    for (let i = 0; i < 700; i++) {
      if (!winner) {
        try {
          const ref = await git.getRef({...repo,ref:claim});
          const tag = await git.getTag({...repo,tag_sha:ref.data.object.sha});
          winner = Number(tag.data.message.trim());
          if (!Number.isSafeInteger(winner) || !winner) throw Error('Invalid runner claim');
          core.info('Winning macOS run: '+winner);
        } catch (e) { if (e.status !== 404) throw e; }
      }
      if (winner) {
        const siblings = await runs();
        await Promise.all(siblings.filter(r => r.id !== winner && r.status !== 'completed').map(r=>cancel(r.id)));
        const run = (await actions.getWorkflowRun({...repo,run_id:winner})).data;
        if (run.status === 'completed') {
          if (run.conclusion !== 'success') throw Error('Winning build '+run.html_url+' ended with '+run.conclusion);
          core.setOutput('winner',String(winner)); success = true; return;
        }
      }
      await wait(winner ? 5000 : 2000);
    }
    throw Error('Timed out waiting for an Apple silicon build.');
  } finally {
    const siblings = await runs();
    await Promise.all(siblings.filter(r => r.status !== 'completed' && (!success || r.id!==winner)).map(r=>cancel(r.id)));
    for (const ref of ['heads/'+branch, claim]) {
      try { await git.deleteRef({...repo,ref}); }
      catch (e) { if (![404,422].includes(e.status)) core.warning('Could not remove '+ref+': '+e.message); }
    }
  }
};
