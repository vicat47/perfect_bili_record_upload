/**
 * Node-RED settings 示例。
 *
 * 真实 settings.js 在 NAS 上，包含 adminAuth/httpNodeAuth 的 bcrypt 哈希和
 * credentialSecret，不纳入本仓库。此文件只保留需要人工确认的结构。
 *
 * 部署脚本不会写入真实 settings.js。
 */
module.exports = {
    flowFile: 'flows.json',
    flowFilePretty: true,

    // 编辑器/Admin API 登录。password 必须是 bcrypt 哈希。
    adminAuth: {
        type: 'credentials',
        users: [{
            username: 'admin',
            password: '<bcrypt-hash>',
            permissions: '*'
        }]
    },

    // HTTP In 节点和 uibuilder 的 Basic 认证。
    httpNodeAuth: {
        user: 'user',
        pass: '<bcrypt-hash>'
    },

    uiPort: process.env.PORT || 1880,

    // 真实值由 NAS 的 settings.js 或运行时环境提供；不要提交。
    // credentialSecret: '<credential-secret>',
};
