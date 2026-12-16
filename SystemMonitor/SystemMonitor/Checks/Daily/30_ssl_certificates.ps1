# Checks the certificates bound to IIS (HTTP.sys bindings, IP and SNI) and fails when one
# is missing or expires within sslCertificates.warnDays (default 30)
# Reads the bindings from the registry, so it needs neither the WebAdministration module nor IIS itself

If ( $null -eq $Settings.sslCertificates ) {
    "No sslCertificates section in the settings, skipped"
    return
}

$warnDays = 30
If ( $null -ne $Settings.sslCertificates.warnDays ) {
    $warnDays = [int]$Settings.sslCertificates.warnDays
}

$bindingsRoot = "HKLM:\SYSTEM\CurrentControlSet\Services\HTTP\Parameters"
$bindings = @( Get-ChildItem -Path "$( $bindingsRoot )\SslBindingInfo", "$( $bindingsRoot )\SslSniBindingInfo" -ErrorAction SilentlyContinue )

If ( $bindings.Count -eq 0 ) {
    "No SSL bindings found, skipped"
    return
}

$problems = [System.Collections.Generic.List[String]]::new()

foreach ( $binding in $bindings ) {

    $hash = $binding.GetValue("SslCertHash")
    If ( $null -eq $hash ) {
        continue
    }
    $thumbprint = ( $hash | ForEach-Object { $_.ToString("X2") } ) -join ""
    $store = $binding.GetValue("SslCertStoreName")
    If ( [String]::IsNullOrEmpty($store) ) {
        $store = "MY"
    }
    # Newer Windows versions name the keys with a GUID and keep hostname:port / ip:port in a value
    $name = $binding.GetValue("HostnamePort")
    If ( [String]::IsNullOrEmpty($name) ) {
        $name = $binding.GetValue("IpPort")
    }
    If ( [String]::IsNullOrEmpty($name) ) {
        $name = $binding.PSChildName
    }

    $cert = Get-Item -Path "Cert:\LocalMachine\$( $store )\$( $thumbprint )" -ErrorAction SilentlyContinue
    If ( $null -eq $cert ) {
        $problems.Add("$( $name ): certificate $( $thumbprint ) not found in LocalMachine\$( $store )")
        continue
    }

    $daysLeft = [int][Math]::Floor(( $cert.NotAfter - [DateTime]::Now ).TotalDays)
    "$( $name ): $( $cert.Subject ) valid until $( $cert.NotAfter.ToString("yyyy-MM-dd") ) ($( $daysLeft ) days)"
    If ( $daysLeft -lt $warnDays ) {
        $problems.Add("$( $name ): $( $cert.Subject ) expires $( $cert.NotAfter.ToString("yyyy-MM-dd") ) ($( $daysLeft ) days left)")
    }

}

If ( $problems.Count -gt 0 ) {
    throw ( $problems -join "; " )
}
