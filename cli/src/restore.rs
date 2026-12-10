use std::{
    fs::{self, File, OpenOptions},
    io::ErrorKind,
    os::{fd::AsRawFd, unix::fs::OpenOptionsExt},
    path::{Path, PathBuf},
};

use anyhow::{bail, Context, Result};

use crate::{
    child::OnInterrupt,
    dia::{self, Diapatch},
    env::Env,
    lock,
    signals::Cancelled,
    ui::{self, Ui},
};

fn reserve_staged_updates(env: &Env) -> Result<File> {
    reserve_file(env, ".restore.lock")
}

fn reserve_file(env: &Env, name: &str) -> Result<File> {
    let path = env.support.join(name);
    env.check_yours(&path)?;
    let file = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW)
        .open(path)
        .context("Couldn't reserve staged updates for the restore")?;
    if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } != 0 {
        bail!("Couldn't reserve staged updates. Wait for any update already installing, then try again.");
    }
    Ok(file)
}

struct ParkedStage {
    staged: PathBuf,
    parked: PathBuf,
}

impl ParkedStage {
    fn park(support: &Path) -> Result<Option<Self>> {
        let staged = support.join("staged");
        let parked = support.join(".restore-staged");
        if parked.try_exists()? {
            if staged.try_exists()? {
                bail!(
                    "An interrupted restore left updates in {} and {}.",
                    parked.display(),
                    staged.display()
                );
            }
        } else if let Err(error) = fs::rename(&staged, &parked) {
            if error.kind() == ErrorKind::NotFound {
                return Ok(None);
            }
            return Err(error).context("Couldn't park staged updates for the restore");
        }
        Ok(Some(Self { staged, parked }))
    }

    fn finish(self, restored: bool) -> Result<()> {
        if restored {
            match fs::remove_dir_all(&self.parked) {
                Err(error) if error.kind() == ErrorKind::NotFound => Ok(()),
                result => result.context("Couldn't remove the parked updates after restoring Dia"),
            }
        } else {
            fs::rename(&self.parked, &self.staged).with_context(|| {
                format!(
                    "Couldn't return the parked updates from {}",
                    self.parked.display()
                )
            })
        }
    }
}

pub fn run(env: &Env, ui: &Ui, mut purge: bool) -> Result<()> {
    let diapatch = Diapatch::find(env)?;
    if !ui.interactive && !ui.yes {
        bail!("Restoring asks for confirmation. Run it in a terminal, or add --yes.");
    }
    if !ui.yes {
        let restore = ui::prompt(
            cliclack::confirm(
                "Restore the original Dia? It goes back to updating itself, without tweaks.",
            )
            .initial_value(false)
            .interact(),
        )?;
        if !restore {
            return Err(Cancelled::nothing_changed().into());
        }
        if !purge {
            purge = ui::prompt(
                cliclack::confirm(
                    "Also delete DiaTweaks' files? You'd need install.sh to patch Dia again.",
                )
                .initial_value(false)
                .interact(),
            )?;
        }
        let what = if purge {
            "Dia quits, reopens as the original app, and DiaTweaks' files are deleted."
        } else {
            "Dia quits and reopens as the original app."
        };
        let sure = ui::prompt(
            cliclack::confirm(format!("Are you sure? {what}"))
                .initial_value(false)
                .interact(),
        )?;
        if !sure {
            return Err(Cancelled::nothing_changed().into());
        }
    }
    let _lock = lock::acquire(env, ui)?;

    let spinner = ui.spinner("Restoring the original Dia");
    let _restoring = spinner.check(reserve_staged_updates(env))?;
    let installer = spinner.check(reserve_file(env, "diapatch.log"))?;
    let parked = spinner.check(ParkedStage::park(&env.support))?;
    let was_running = dia::is_running(&env.app);
    let result = (|| {
        if was_running {
            dia::quit(&env.app)?;
        }
        drop(installer);
        let mut args = vec!["uninstall"];
        if was_running {
            args.push("--relaunch");
        }
        if purge {
            args.push("--purge");
        }
        let done = diapatch.run(
            &args,
            OnInterrupt::Finish("Finishing so Dia isn't left half-restored…"),
            &spinner,
        )?;
        if !done.status.success() {
            return Err(done.failure("Couldn't restore Dia:", 5, &env.support));
        }
        Ok(())
    })();
    if let Some(parked) = parked {
        if let Err(error) = parked.finish(result.is_ok()) {
            return Err(spinner.fail(match result {
                Ok(()) => error,
                Err(restore) => restore.context(format!("{error:#}")),
            }));
        }
    }
    spinner.check(result)?;
    if purge {
        match fs::remove_dir(&env.support) {
            Err(error)
                if matches!(
                    error.kind(),
                    ErrorKind::NotFound | ErrorKind::DirectoryNotEmpty
                ) => {}
            result => spinner
                .check(result.context("Couldn't remove the empty DiaTweaks support directory"))?,
        }
    }
    let label = match dia::version_of(&env.app) {
        Some(version) => format!("the original Dia {version}"),
        None => "the original Dia".into(),
    };
    spinner.stop(if was_running {
        format!("Restored {label} and reopened it")
    } else {
        format!("Restored {label}")
    });
    ui.done(if purge {
        "DiaTweaks is removed. Your tweak settings stay in case you install it again."
    } else {
        "Dia is the original app again. Run `diatweaks update` to patch it again."
    });
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn restore_reserves_the_updates_until_it_finishes() {
        let dir = tempfile::tempdir().unwrap();
        let env = Env::at(dir.path());
        let restoring = reserve_staged_updates(&env).unwrap();
        let update = OpenOptions::new()
            .read(true)
            .open(dir.path().join(".restore.lock"))
            .unwrap();
        let try_shared =
            || unsafe { libc::flock(update.as_raw_fd(), libc::LOCK_SH | libc::LOCK_NB) };
        assert_eq!(try_shared(), -1);
        drop(restoring);
        assert_eq!(try_shared(), 0);
    }
}
