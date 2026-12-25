param([Parameter(Mandatory)][string]$App)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$element = [System.Windows.Automation.AutomationElement]
$types = [System.Windows.Automation.ControlType]

Add-Type -Namespace Loom -Name ScreenReader -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool SystemParametersInfo(uint action, uint value, ref int result, uint flags);
[System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool SystemParametersInfo(uint action, uint value, System.IntPtr result, uint flags);
public static bool Get() { int on = 0; SystemParametersInfo(0x46, 0, ref on, 0); return on != 0; }
public static void Set(bool on) { SystemParametersInfo(0x47, on ? 1u : 0u, System.IntPtr.Zero, 3); }
'@

function Get-Value($Node) {
    $pattern = $null
    if ($Node.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern, [ref]$pattern)) { $pattern.Current.Value }
}

function Wait-For([scriptblock]$Find, [string]$What) {
    for ($try = 0; $try -lt 100; $try++) {
        if ($process.HasExited) { throw "LoomDesktop exited with $($process.ExitCode)" }
        try { $found = & $Find } catch [System.Windows.Automation.ElementNotAvailableException] { $found = $null }
        if ($found) { return $found }
        Start-Sleep -Milliseconds 100
    }
    throw "timed out: $What"
}

function Get-Node { $window.FindAll('Descendants', [System.Windows.Automation.Condition]::TrueCondition) }

function Find-Node($Type, [string]$Name) {
    Get-Node | Where-Object { $_.Current.ControlType -eq $Type -and $_.Current.Name -eq $Name } | Select-Object -First 1
}

function Get-Pattern($Type, [string]$Name, $Pattern) {
    (Wait-For { Find-Node $Type $Name } "$($Type.ProgrammaticName) $Name").GetCurrentPattern($Pattern::Pattern)
}

function Get-State { Get-Node | ForEach-Object { $_.Current.Name } | Where-Object { $_ -like 'state *' } | Select-Object -First 1 }

function Assert-State([string]$Text) { $null = Wait-For { (Get-State) -ceq $Text } "'$Text', last '$(Get-State)'" }

function Assert-Secret([bool]$On, [string]$Reader) {
    foreach ($word in 'amber leaf', 'river stone') {
        $null = Wait-For { [bool](Get-Node | Where-Object { $_.Current.Name -like "*$word*" -or $_.Current.HelpText -like "*$word*" -or (Get-Value $_) -like "*$word*" }) -eq $On } "'$word' with $Reader $On"
    }
    "$Reader $On"
}

function Test-Narrator {
    $mutex = $null
    $found = [System.Threading.Mutex]::TryOpenExisting('NarratorRunning', [ref]$mutex)
    if ($found) { $mutex.Dispose() }
    $found
}

function Set-Narrator([bool]$On) {
    if ($script:narrator) { $script:narrator.Dispose(); $script:narrator = $null }
    if ($On) { $script:narrator = New-Object System.Threading.Mutex($false, 'NarratorRunning') }
    $state = 'HKCU:\Software\Microsoft\Narrator\NoRoam'
    if (-not (Test-Path $state)) { $null = New-Item $state -Force }
    Set-ItemProperty $state RunningState ([int]$On) -Type DWord
}

$process = Start-Process "$App\LoomDesktop.exe" -ArgumentList "`"$PSScriptRoot\access.loom`" --size 420x560" -PassThru
try {
    $owned = New-Object System.Windows.Automation.PropertyCondition($element::ProcessIdProperty, $process.Id)
    $window = Wait-For { $element::RootElement.FindFirst('Children', $owned) } 'the window'
    $null = Wait-For { Get-State } 'the screen'
    if ([Environment]::OSVersion.Version.Build -ge 26100 -and (Get-CimInstance Win32_Process -Filter "ParentProcessId = $($process.Id) AND Name = 'conhost.exe'")) {
        throw 'a console opens next to the window'
    }
    foreach ($node in Get-Node) { "$($node.Current.ControlType.ProgrammaticName) '$($node.Current.Name)' $($node.Current.BoundingRectangle)" }
    if (Get-Node | Where-Object { $_.Current.Name -like '*Nothing here*' }) { throw 'a view with the role none is exposed' }
    $line = (Wait-For { Find-Node $types::Text 'Read the rules' } 'the rules text').Current.BoundingRectangle
    $rules = (Wait-For { Find-Node $types::Hyperlink 'rules' } 'the rules link').Current.BoundingRectangle
    if ($rules.Width -le 0 -or $rules.Left -le $line.Left -or [Math]::Abs($rules.Right - $line.Right) -gt 1) {
        throw "expected the link at the right edge of the text, got $rules in $line"
    }
    Assert-State 'state false 40 0 0 none'
    (Get-Pattern $types::Button 'Save' ([System.Windows.Automation.InvokePattern])).Invoke()
    Assert-State 'state false 40 1 0 none'
    (Get-Pattern $types::RadioButton 'Night' ([System.Windows.Automation.SelectionItemPattern])).Select()
    Assert-State 'state false 40 1 1 none'
    (Get-Pattern $types::Hyperlink 'rules' ([System.Windows.Automation.InvokePattern])).Invoke()
    Assert-State 'state false 40 1 1 https://example.com/rules'
    (Get-Pattern $types::Button 'Alerts' ([System.Windows.Automation.TogglePattern])).Toggle()
    Assert-State 'state true 40 1 1 https://example.com/rules'
    (Get-Pattern $types::Slider 'Volume' ([System.Windows.Automation.RangeValuePattern])).SetValue(70)
    Assert-State 'state true 70 1 1 https://example.com/rules'
    (Find-Node $types::Edit 'Name').SetFocus()
    $null = Wait-For { (Find-Node $types::Edit 'Name').Current.HasKeyboardFocus } 'the focused field'
    $below = Find-Node $types::Button 'Below'
    if (-not $below -or $below.Current.BoundingRectangle.Width -gt 0) { throw 'a button that is scrolled out must be there without a size' }
    $below.GetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()
    $null = Wait-For { (Find-Node $types::Button 'Below').Current.BoundingRectangle.Width -gt 0 } 'the button in sight'
    if (Test-Narrator) { throw 'turn Narrator off first' }
    $before = [Loom.ScreenReader]::Get()
    try {
        foreach ($on in $false, $true, $false) {
            [Loom.ScreenReader]::Set($on)
            Assert-Secret $on 'the screen reader flag'
        }
        foreach ($on in $true, $false, $true, $false) {
            Set-Narrator $on
            Assert-Secret $on 'Narrator'
        }
    } finally {
        Set-Narrator $false
        [Loom.ScreenReader]::Set($before)
    }
    'passed'
} finally {
    if (-not $process.HasExited) { $process.Kill() }
}
