BeforeAll {
  . $PSScriptRoot/lib/lib.ps1
}

Describe "WSL shutdown" {
  BeforeAll {
    $distro = [Distro]::new()
  }

  It "stops systemd services before shutting down the VM" {
    & wsl.exe -d $distro.id -- sudo systemd-run `
      "--unit=test-shutdown.service" `
      --service-type=oneshot `
      --remain-after-exit `
      "--property=ExecStop=/run/current-system/sw/bin/touch /shutdown-ok" `
      "/run/current-system/sw/bin/true"
    $LASTEXITCODE | Should -Be 0

    $distro.Launch("test -f /shutdown-ok")
    $LASTEXITCODE | Should -Not -Be 0

    # & wsl.exe --shutdown
    $distro.Shutdown()
    $LASTEXITCODE | Should -Be 0

    $distro.Launch("test -f /shutdown-ok")
    $LASTEXITCODE | Should -Be 0
  }

  AfterAll {
    $distro.Uninstall()
  }
}
