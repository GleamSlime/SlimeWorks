use super::*;

impl LocationRuntime {
    pub(super) fn list_devices(&self) -> Result<Value, String> {
        let (program, _pairing) = self.program_and_pairing()?;
        if !Path::new(&program).is_file() {
            if let Some(wireless_program) = external_backend::resolve_program() {
                external_backend::check_version(&wireless_program)?;
                let devices = external_backend::list_devices(&wireless_program)?;
                return self.store_listed_devices(devices);
            }
            return Err(crate::missing_enumeration_tools_error());
        }
        let command = build_command(
            program,
            "00000000-0000-0000-0000-000000000000",
            CommandKind::ListDetails,
            None,
        )
        .map_err(|e| format!("构造设备枚举命令失败: {e}"))?;
        let output = run_command(
            &command.program,
            &command.args,
            None,
            Duration::from_secs(20),
        )
        .map_err(sanitize_error)?;
        if !output.status.success() {
            return Err(classify_tool_error(&output.stderr, "枚举设备失败", None));
        }
        let devices = parse_device_list(&output.stdout).map_err(sanitize_error)?;
        self.store_listed_devices(devices)
    }

    fn store_listed_devices(&self, devices: Vec<ConnectedDevice>) -> Result<Value, String> {
        let mut inner = self.lock()?;
        inner.devices.clear();
        inner.aliases.clear();
        let mut result = Vec::new();
        for device in devices {
            let alias = device_alias(&device.udid);
            inner.aliases.insert(alias.clone(), device.udid.clone());
            result.push(public_device(&device, &alias));
            inner.devices.insert(device.udid.clone(), device);
        }
        Ok(json!({"devices": result, "count": result.len()}))
    }

    pub(super) fn resolve_udid(&self, params: &Value) -> Result<String, String> {
        let device_id = string_param(params, "device_id")?;
        let inner = self.lock()?;
        if let Some(udid) = inner.aliases.get(&device_id) {
            return Ok(udid.clone());
        }
        // 仅允许本次枚举得到的完整 UDID，不接受任意路径或自由文本。
        if inner.devices.contains_key(&device_id) {
            return Ok(device_id);
        }
        Err("目标设备已失效，请重新检测设备".to_string())
    }

    pub(super) fn alias_for_udid(&self, udid: &str) -> Result<String, String> {
        let inner = self.lock()?;
        inner
            .aliases
            .iter()
            .find_map(|(alias, candidate)| (candidate == udid).then(|| alias.clone()))
            .ok_or_else(|| "设备别名不存在，请重新检测".to_string())
    }

    pub(super) fn device_backend(&self, udid: &str) -> Result<DeviceBackend, String> {
        let inner = self.lock()?;
        let device = inner
            .devices
            .get(udid)
            .ok_or_else(|| "目标设备已失效，请重新检测设备".to_string())?;
        Ok(
            if external_backend::uses_external_backend(&device.connection_type) {
                DeviceBackend::ExternalWireless
            } else {
                DeviceBackend::GoIos
            },
        )
    }

    pub(super) fn ensure_wireless_tool(&self) -> Result<PathBuf, String> {
        let program =
            external_backend::resolve_program().ok_or_else(external_backend::missing_tool_error)?;
        external_backend::check_version(&program)?;
        Ok(program)
    }
}
