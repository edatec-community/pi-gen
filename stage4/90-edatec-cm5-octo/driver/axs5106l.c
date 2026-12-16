// SPDX-License-Identifier: GPL-2.0
/*
 * ChipSourceTek AXS5106L I2C Capacitive Touchscreen Driver
 * Adapted for Raspberry Pi CM5 (Linux 6.18+)
 */

#include <linux/delay.h>
#include <linux/gpio/consumer.h>
#include <linux/i2c.h>
#include <linux/input.h>
#include <linux/input/mt.h>
#include <linux/input/touchscreen.h>
#include <linux/interrupt.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/workqueue.h>

#define AXS5106L_REG_TOUCH_DATA		0x01
#define AXS5106L_READ_LEN		14
#define AXS5106L_MAX_POINTS		2
#define AXS5106L_DEFAULT_MAX_X		172
#define AXS5106L_DEFAULT_MAX_Y		320
#define AXS5106L_RELEASE_TIMEOUT_MS	50

struct axs5106l_ts {
	struct i2c_client *client;
	struct input_dev *input;
	struct gpio_desc *reset_gpio;
	struct touchscreen_properties prop;
	struct delayed_work release_work;
	struct mutex lock;
	bool touched;
};

static int axs5106l_read_data(struct i2c_client *client, u8 *buf)
{
	const u8 reg = AXS5106L_REG_TOUCH_DATA;
	int ret;

	/* Use separate write + read transactions to avoid Repeated-START issues */
	ret = i2c_master_send(client, &reg, 1);
	if (ret != 1)
		return ret < 0 ? ret : -EIO;

	ret = i2c_master_recv(client, buf, AXS5106L_READ_LEN);
	if (ret != AXS5106L_READ_LEN)
		return ret < 0 ? ret : -EIO;

	return 0;
}

static void axs5106l_release_all(struct axs5106l_ts *ts)
{
	if (!ts->touched)
		return;

	input_mt_sync_frame(ts->input);
	input_sync(ts->input);
	ts->touched = false;
}

static void axs5106l_release_work(struct work_struct *work)
{
	struct axs5106l_ts *ts = container_of(to_delayed_work(work),
					      struct axs5106l_ts, release_work);

	mutex_lock(&ts->lock);
	axs5106l_release_all(ts);
	mutex_unlock(&ts->lock);
}

static irqreturn_t axs5106l_irq_thread(int irq, void *dev_id)
{
	struct axs5106l_ts *ts = dev_id;
	u8 buf[AXS5106L_READ_LEN];
	u8 count;
	int i, ret;

	mutex_lock(&ts->lock);

	ret = axs5106l_read_data(ts->client, buf);
	if (ret) {
		dev_err_ratelimited(&ts->client->dev,
				    "failed to read touch data: %d\n", ret);
		goto out;
	}

	count = buf[1] & 0x0F;
	if (count > AXS5106L_MAX_POINTS)
		count = AXS5106L_MAX_POINTS;

	if (count > 0) {
		for (i = 0; i < count; i++) {
			u16 x = ((buf[2 + i * 6] & 0x0F) << 8) | buf[3 + i * 6];
			u16 y = ((buf[4 + i * 6] & 0x0F) << 8) | buf[5 + i * 6];

			input_mt_slot(ts->input, i);
			input_mt_report_slot_state(ts->input, MT_TOOL_FINGER, true);
			touchscreen_report_pos(ts->input, &ts->prop, x, y, true);
		}
		input_mt_sync_frame(ts->input);
		input_sync(ts->input);
		ts->touched = true;

		/* Fallback release timer in case no lift-up IRQ frame is emitted */
		mod_delayed_work(system_wq, &ts->release_work,
				 msecs_to_jiffies(AXS5106L_RELEASE_TIMEOUT_MS));
	} else {
		cancel_delayed_work(&ts->release_work);
		axs5106l_release_all(ts);
	}

out:
	mutex_unlock(&ts->lock);
	return IRQ_HANDLED;
}

static void axs5106l_cancel_work_action(void *data)
{
	struct axs5106l_ts *ts = data;

	cancel_delayed_work_sync(&ts->release_work);
}

static int axs5106l_probe(struct i2c_client *client)
{
	struct device *dev = &client->dev;
	struct axs5106l_ts *ts;
	struct input_dev *input;
	u8 buf[AXS5106L_READ_LEN];
	int ret;

	if (!i2c_check_functionality(client->adapter, I2C_FUNC_I2C))
		return -EOPNOTSUPP;

	if (client->irq <= 0)
		return dev_err_probe(dev, -EINVAL, "no IRQ specified in DT\n");

	ts = devm_kzalloc(dev, sizeof(*ts), GFP_KERNEL);
	if (!ts)
		return -ENOMEM;

	ts->client = client;
	mutex_init(&ts->lock);
	INIT_DELAYED_WORK(&ts->release_work, axs5106l_release_work);
	i2c_set_clientdata(client, ts);

	/* Hardware reset: DT uses GPIO_ACTIVE_LOW (1 = physical LOW, 0 = physical HIGH) */
	ts->reset_gpio = devm_gpiod_get_optional(dev, "reset", GPIOD_OUT_HIGH);
	if (IS_ERR(ts->reset_gpio))
		return dev_err_probe(dev, PTR_ERR(ts->reset_gpio),
				     "failed to get reset gpio\n");

	if (ts->reset_gpio) {
		gpiod_set_value_cansleep(ts->reset_gpio, 1);
		msleep(50);
		gpiod_set_value_cansleep(ts->reset_gpio, 0);
		msleep(200);
	}

	/* Verify chip responds on I2C bus */
	ret = axs5106l_read_data(client, buf);
	if (ret)
		return dev_err_probe(dev, ret,
				     "AXS5106L not responding at 0x%02x\n",
				     client->addr);

	input = devm_input_allocate_device(dev);
	if (!input)
		return -ENOMEM;

	ts->input = input;
	input->name = "AXS5106L Capacitive TouchScreen";
	input->id.bustype = BUS_I2C;

	input_set_abs_params(input, ABS_MT_POSITION_X, 0,
			     AXS5106L_DEFAULT_MAX_X - 1, 0, 0);
	input_set_abs_params(input, ABS_MT_POSITION_Y, 0,
			     AXS5106L_DEFAULT_MAX_Y - 1, 0, 0);

	touchscreen_parse_properties(input, true, &ts->prop);

	ret = input_mt_init_slots(input, AXS5106L_MAX_POINTS,
				  INPUT_MT_DIRECT | INPUT_MT_DROP_UNUSED);
	if (ret)
		return dev_err_probe(dev, ret, "failed to init MT slots\n");

	/* Register work cleanup BEFORE IRQ so devm tears down IRQ first */
	ret = devm_add_action_or_reset(dev, axs5106l_cancel_work_action, ts);
	if (ret)
		return ret;

	ret = devm_request_threaded_irq(dev, client->irq, NULL,
					axs5106l_irq_thread, IRQF_ONESHOT,
					dev_name(dev), ts);
	if (ret)
		return dev_err_probe(dev, ret, "failed to request IRQ %d\n",
				     client->irq);

	ret = input_register_device(input);
	if (ret)
		return dev_err_probe(dev, ret, "failed to register input dev\n");

	dev_info(dev, "AXS5106L touchscreen initialized (irq=%d)\n", client->irq);
	return 0;
}

static const struct of_device_id axs5106l_of_match[] = {
	{ .compatible = "chipsourcetek,axs5106l" },
	{ /* sentinel */ }
};
MODULE_DEVICE_TABLE(of, axs5106l_of_match);

static const struct i2c_device_id axs5106l_id[] = {
	{ "axs5106l" },
	{ /* sentinel */ }
};
MODULE_DEVICE_TABLE(i2c, axs5106l_id);

static struct i2c_driver axs5106l_driver = {
	.driver = {
		.name = "axs5106l",
		.of_match_table = axs5106l_of_match,
	},
	.probe = axs5106l_probe,
	.id_table = axs5106l_id,
};
module_i2c_driver(axs5106l_driver);

MODULE_AUTHOR("Custom BSP");
MODULE_DESCRIPTION("ChipSourceTek AXS5106L I2C Touchscreen Driver");
MODULE_LICENSE("GPL");
