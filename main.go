// sudoguard toggles time-limited passwordless sudo for users who already have sudo.
package main

import (
	"flag"
	"fmt"
	"os"
	"os/exec"
	"strings"
	"time"
)

const usage = `Usage:
  sudo sudoguard allow <user> [-d hours]   passwordless sudo, default 1 hour, max 8760
  sudo sudoguard decline <user>            require a password again`

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "sudoguard:", err)
		os.Exit(1)
	}
}

func run(args []string) error {
	if len(args) < 2 {
		return fmt.Errorf("missing arguments\n%s", usage)
	}
	cmd, name := args[0], args[1]
	fs := flag.NewFlagSet(cmd, flag.ExitOnError)
	fs.Usage = func() { fmt.Fprintln(os.Stderr, usage) }
	hours := 1
	switch cmd {
	case "allow":
		fs.IntVar(&hours, "d", 1, "duration in hours")
	case "decline":
	default:
		return fmt.Errorf("unknown command %q\n%s", cmd, usage)
	}
	fs.Parse(args[2:])
	if fs.NArg() > 0 {
		return fmt.Errorf("unexpected argument %q\n%s", fs.Arg(0), usage)
	}
	if hours < 1 || hours > 8760 {
		return fmt.Errorf("-d must be between 1 and 8760 hours")
	}
	if os.Geteuid() != 0 {
		return fmt.Errorf("must be run as root (use sudo)")
	}

	// id(1) also finds LDAP/SSSD users, which os/user misses in a static Linux binary.
	out, err := exec.Command("/usr/bin/id", "-u", "--", name).Output()
	if err != nil {
		return fmt.Errorf("unknown user %q", name)
	}
	uid := strings.TrimSpace(string(out))
	// The uid keeps dots out of the filename (sudo skips such files); "zz-" sorts last, and the last match wins.
	path := "/etc/sudoers.d/zz-sudoguard-" + uid

	if cmd == "decline" {
		if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
			return err
		}
		fmt.Printf("sudoguard's passwordless sudo is off for %s\n", name)
		return nil
	}

	// The rule grants ALL, so only give it to someone who can already get a root shell.
	if err := exec.Command("/usr/bin/sudo", "-n", "-l", "-U", name, "/bin/sh").Run(); err != nil {
		return fmt.Errorf("%s does not have full sudo access; sudoguard only toggles the password", name)
	}
	until := time.Now().Add(time.Duration(hours) * time.Hour)
	if err := install(path, fmt.Sprintf("# sudoguard: %q\n#%s ALL=(ALL:ALL) NOTAFTER=%s NOPASSWD: ALL\n",
		name, uid, until.UTC().Format("20060102150405Z"))); err != nil {
		return err
	}
	fmt.Printf("%s has passwordless sudo until %s\n", name, until.Format("2006-01-02 15:04:05 MST"))
	return nil
}

// install validates the rule before moving it into place, so sudo never sees a broken file.
func install(path, rule string) error {
	// sudo ignores files with a dot in the name, so the temp file is never active.
	f, err := os.CreateTemp("/etc/sudoers.d", "sudoguard.*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	defer f.Close()
	if _, err := f.WriteString(rule); err != nil {
		return err
	}
	if err := f.Chmod(0o440); err != nil {
		return err
	}
	if out, err := exec.Command("/usr/sbin/visudo", "-cf", f.Name()).CombinedOutput(); err != nil {
		if strings.Contains(string(out), "sudo-rs") {
			return fmt.Errorf("this system uses sudo-rs, which does not support NOTAFTER; nothing was changed.\n" +
				"Switch to the original sudo first: sudo update-alternatives --set sudo /usr/bin/sudo.ws")
		}
		return fmt.Errorf("visudo rejected the rule: %w\n%s", err, out)
	}
	return os.Rename(f.Name(), path)
}
