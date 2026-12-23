use anyhow::{bail, Result};

use crate::{
    child::OnInterrupt,
    dia::{self, Diapatch},
    env::Env,
    lock,
    signals::{self, Cancelled},
    ui::Ui,
};

const FINISHING: &str = "Finishing the install so Dia isn't left half-patched…";

pub fn run(env: &Env, ui: &Ui) -> Result<()> {
    let diapatch = Diapatch::find(env)?;
    if !env.app.exists() {
        bail!(
            "Dia isn't installed at {}. Get it from https://www.diabrowser.com first.",
            env.app.display()
        );
    }
    let _lock = lock::acquire(env, ui)?;
    if !ui.proceed("Update DiaTweaks? It installs the latest release, then reopens Dia.")? {
        return Err(Cancelled::nothing_changed().into());
    }

    let spinner = ui.spinner("Downloading the latest DiaTweaks");
    let download =
        spinner.check(diapatch.run(&["self-update"], OnInterrupt::StopDownloads, &spinner))?;
    if signals::interrupted() {
        let staged = download.status.success()
            && env.support.join("staged/DiaTweaks/release.plist").exists();
        let cancelled = if staged {
            Cancelled(
                "Stopped after the new DiaTweaks was downloaded. Run `diatweaks update` to install it."
                    .into(),
            )
        } else {
            Cancelled::nothing_changed()
        };
        return Err(spinner.fail(cancelled.into()));
    }
    if !download.status.success() {
        return Err(spinner.fail(download.failure("Couldn't update DiaTweaks.", 3, &env.support)));
    }
    let download_note = download.output.trim().lines().last().map(str::to_owned);
    let done = spinner.check(diapatch.run(
        &["apply", "--tweaks"],
        OnInterrupt::Finish(FINISHING),
        &spinner,
    ))?;
    if !done.status.success() {
        return Err(spinner.fail(done.failure("Couldn't install DiaTweaks:", 3, &env.support)));
    }
    spinner.stop(
        done.output
            .trim()
            .lines()
            .last()
            .or(download_note.as_deref())
            .unwrap_or("DiaTweaks is up to date"),
    );
    if signals::interrupted() {
        bail!(Cancelled(
            "Stopped after updating DiaTweaks. Run `diatweaks update` to patch Dia.".into()
        ));
    }

    let spinner = ui.spinner("Patching Dia and reopening it");
    let done = spinner.check(diapatch.run(
        &["install", "--relaunch"],
        OnInterrupt::Finish(FINISHING),
        &spinner,
    ))?;
    if !done.status.success() {
        return Err(spinner.fail(done.failure("Couldn't patch Dia:", 12, &env.support)));
    }
    // diapatch also succeeds when Dia didn't quit in time and the patched copy is still waiting.
    let waiting = dia::staged_ready(&env.support);
    let (step, summary) = outcome(
        waiting,
        dia::is_patched(&env.app),
        waiting || dia::came_back(&env.app),
    );
    spinner.stop(step);
    ui.done(summary);
    Ok(())
}

fn outcome(waiting: bool, patched: bool, running: bool) -> (&'static str, &'static str) {
    match (waiting, patched, running) {
        (true, true, _) => (
            "Dia hasn't quit yet",
            "DiaTweaks is updated. The patched Dia installs the next time you quit Dia.",
        ),
        (true, false, _) => (
            "Dia hasn't quit yet",
            "DiaTweaks is updated, but Dia isn't patched yet. Quit Dia, then run `diatweaks update` again.",
        ),
        (false, _, false) => ("Patched Dia", "DiaTweaks is up to date. Open Dia to use it."),
        (false, _, true) => ("Patched Dia", "DiaTweaks is up to date."),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn says_what_is_left_to_do_after_patching() {
        assert_eq!(
            outcome(false, true, true),
            ("Patched Dia", "DiaTweaks is up to date.")
        );
        assert!(outcome(false, true, false).1.contains("Open Dia"));
        assert!(outcome(true, true, true)
            .1
            .contains("next time you quit Dia"));
        let (step, summary) = outcome(true, false, true);
        assert_ne!(step, "Patched Dia");
        assert!(summary.contains("Quit Dia, then run `diatweaks update`"));
    }
}
