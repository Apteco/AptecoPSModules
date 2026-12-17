


function Import-LibFolder {
    [CmdletBinding()]
    param (

    )

    begin {

    }

    process {


        # This installation includes Mimekit
        Import-Dependency -LoadWholePackageFolder -LocalPackageFolder "$( $Script:localLibFolder )"

        # TODO save an indikator or bool flag, if it already has been installed
        $Script:libFolderLoadedIndicator = $true

    }

    end {

    }
}
